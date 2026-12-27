//! Lo único que sale a la red: el iPhone, siempre con el código.

use std::fs::File;
use std::sync::Arc;
use std::thread;
use std::time::Duration;

use hmac::{Hmac, Mac};
use serde_json::{json, Value};
use sha2::Sha256;
use tiny_http::{Header, Method, Request, Response, Server};

use crate::store::Store;

pub const PORT: u16 = 8787;
const MAX_JSON: u64 = 5 * 1024 * 1024;
const MAX_FILE: u64 = 4 * 1024 * 1024 * 1024;

pub fn bind(address: &str) -> Option<Server> {
    Server::http(address).ok()
}

pub fn run(server: Server, store: Arc<Store>) {
    let keeper = store.clone();
    thread::spawn(move || loop {
        // La ventana de 14 días del notch avanza aunque el iPhone no vuelva.
        if let Err(error) = keeper.export_calendar() {
            eprintln!("calendario: {error}");
        }
        thread::sleep(Duration::from_secs(3600));
    });
    for request in server.incoming_requests() {
        let store = store.clone();
        thread::spawn(move || handle(request, &store));
    }
}

fn header(name: &str, value: &str) -> Header {
    Header::from_bytes(name.as_bytes(), value.as_bytes()).expect("cabecera fija")
}

fn reply(request: Request, status: u16, body: Value) {
    let response = Response::from_string(body.to_string())
        .with_status_code(status)
        .with_header(header("Content-Type", "application/json"));
    let _ = request.respond(response);
}

fn decode(text: &str) -> String {
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut index = 0;
    while index < bytes.len() {
        let hex = bytes.get(index + 1..index + 3).and_then(|h| std::str::from_utf8(h).ok());
        match (bytes[index], hex.and_then(|h| u8::from_str_radix(h, 16).ok())) {
            (b'%', Some(value)) => {
                out.push(value);
                index += 3;
            }
            (byte, _) => {
                out.push(byte);
                index += 1;
            }
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn parameter(query: &str, name: &str) -> String {
    query
        .split('&')
        .filter_map(|pair| pair.split_once('='))
        .find(|(key, _)| *key == name)
        .map(|(_, value)| decode(value))
        .unwrap_or_default()
}

/// Comparación sin atajos, para no dar pistas del código por el tiempo.
fn same(a: &str, b: &str) -> bool {
    a.len() == b.len() && a.bytes().zip(b.bytes()).fold(0, |acc, (x, y)| acc | (x ^ y)) == 0
}

pub fn proof(code: &str, nonce: &str) -> String {
    let mut mac = Hmac::<Sha256>::new_from_slice(code.as_bytes()).expect("HMAC admite cualquier clave");
    mac.update(format!("uranio:{nonce}").as_bytes());
    mac.finalize().into_bytes().iter().map(|byte| format!("{byte:02x}")).collect()
}

fn handle(mut request: Request, store: &Store) {
    let url = request.url().to_string();
    let (path, query) = url.split_once('?').unwrap_or((&url, ""));
    let method = request.method().clone();

    // Demuestra que esta PC conoce el código, sin que nadie tenga que enviarlo.
    if method == Method::Get && path == "/api/hello" {
        let nonce = parameter(query, "nonce");
        return reply(request, 200, json!({ "proof": proof(&store.code, &nonce) }));
    }

    let sent = request
        .headers()
        .iter()
        .find(|h| h.field.equiv("X-Uranio-Code"))
        .map(|h| h.value.as_str().trim().to_lowercase())
        .unwrap_or_default();
    if !same(&sent, &store.code) {
        return reply(request, 401, json!({ "error": "código incorrecto" }));
    }
    let length = request.body_length().map(|n| n as u64);

    match (&method, path) {
        (Method::Get, "/api/ping") => reply(request, 200, json!({ "ok": true })),
        (Method::Get, "/api/outbox") => {
            let files: Vec<Value> = store
                .listing("para-iphone")
                .iter()
                .map(|f| json!({ "name": f.name, "size": f.size }))
                .collect();
            reply(request, 200, Value::Array(files))
        }
        (Method::Get, "/api/outbox/file") => {
            match store.find("para-iphone", &parameter(query, "name")).and_then(|p| File::open(p).ok()) {
                Some(file) => {
                    let response = Response::from_file(file)
                        .with_header(header("Content-Type", "application/octet-stream"));
                    let _ = request.respond(response);
                }
                None => reply(request, 404, json!({ "error": "no existe" })),
            }
        }
        (Method::Post, "/api/sync") => {
            if length.is_none_or(|n| n > MAX_JSON) {
                return reply(request, 413, json!({ "error": "tamaño no válido" }));
            }
            let data: Option<Value> = serde_json::from_reader(request.as_reader()).ok();
            match data.filter(Value::is_object) {
                Some(data) => match store.merge(&data) {
                    Ok(()) => reply(request, 200, json!({ "ok": true })),
                    Err(_) => reply(request, 500, json!({ "error": "no se pudo guardar" })),
                },
                None => reply(request, 400, json!({ "error": "JSON no válido" })),
            }
        }
        (Method::Put, "/api/upload") => {
            let kind = parameter(query, "kind");
            if kind != "fotos" && kind != "archivos" {
                return reply(request, 400, json!({ "error": "tipo no válido" }));
            }
            let Some(length) = length.filter(|n| *n <= MAX_FILE) else {
                return reply(request, 413, json!({ "error": "tamaño no válido" }));
            };
            match store.save(&kind, &parameter(query, "name"), request.as_reader(), length) {
                Ok(name) => reply(request, 200, json!({ "ok": true, "name": name })),
                Err(_) => reply(request, 500, json!({ "error": "no se pudo guardar" })),
            }
        }
        _ => reply(request, 404, json!({ "error": "no existe" })),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{Read, Write};
    use std::net::TcpStream;
    use std::path::PathBuf;

    fn start(name: &str) -> (String, Arc<Store>, PathBuf) {
        let root = std::env::temp_dir().join(format!("uranio-test-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        let store = Arc::new(Store::open(root.clone(), Some(root.join("cal/uranio.ics"))).unwrap());
        let server = bind("127.0.0.1:0").unwrap();
        let address = server.server_addr().to_string();
        let shared = store.clone();
        thread::spawn(move || run(server, shared));
        (address, store, root)
    }

    fn call(address: &str, method: &str, path: &str, code: &str, body: &str) -> (u16, String) {
        let mut stream = TcpStream::connect(address).unwrap();
        let request = format!(
            "{method} {path} HTTP/1.1\r\nHost: x\r\nConnection: close\r\nX-Uranio-Code: {code}\r\n\
             Content-Length: {}\r\n\r\n{body}",
            body.len()
        );
        stream.write_all(request.as_bytes()).unwrap();
        let mut response = String::new();
        stream.read_to_string(&mut response).unwrap();
        let status = response.split(' ').nth(1).unwrap().parse().unwrap();
        (status, response.split_once("\r\n\r\n").unwrap().1.to_string())
    }

    #[test]
    fn needs_the_code_and_proves_it_without_receiving_it() {
        let (address, store, root) = start("codigo");
        assert_eq!(call(&address, "GET", "/api/ping", "", "").0, 401);
        assert_eq!(call(&address, "POST", "/api/sync", "mal", "{}").0, 401);
        assert_eq!(call(&address, "GET", "/api/ping", &store.code, "").0, 200);
        let (status, body) = call(&address, "GET", "/api/hello?nonce=abc", "", "");
        assert_eq!(status, 200);
        assert!(body.contains(&proof(&store.code, "abc")));
        std::fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn sync_keeps_missing_lists_and_writes_the_calendar() {
        let (address, store, root) = start("sync");
        let body = r#"{"tasks":[{"title":"a"}],"exams":[{"date":"2999-01-01","time":"09:00","subject":"X"}],
                       "events":[{"title":"Cita","start":"2999-01-01T10:00:00Z","end":"2999-01-01T11:00:00Z"}]}"#;
        assert_eq!(call(&address, "POST", "/api/sync", &store.code, body).0, 200);
        assert_eq!(call(&address, "POST", "/api/sync", &store.code, r#"{"tasks":[]}"#).0, 200);
        let state = store.state();
        assert_eq!(state["tasks"], json!([]));
        assert_eq!(state["events"][0]["title"], "Cita");
        assert!(std::fs::read_to_string(root.join("cal/uranio.ics")).unwrap().starts_with("BEGIN:VCALENDAR"));
        std::fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn uploads_never_overwrite_or_escape() {
        let (address, store, root) = start("subida");
        let path = "/api/upload?kind=archivos&name=..%2F..%2Fnota%20a.txt";
        assert_eq!(call(&address, "PUT", path, &store.code, "uno").0, 200);
        assert_eq!(call(&address, "PUT", path, &store.code, "dos").0, 200);
        let mut names: Vec<String> = store.listing("archivos").into_iter().map(|f| f.name).collect();
        names.sort();
        assert_eq!(names, ["nota a (2).txt", "nota a.txt"]);
        assert_eq!(call(&address, "GET", "/api/outbox/file?name=..%2F.codigo", &store.code, "").0, 404);
        std::fs::remove_dir_all(root).unwrap();
    }
}

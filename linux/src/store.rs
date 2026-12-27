//! Datos en disco: lo que manda el iPhone, los archivos y el calendario del notch.

use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::net::UdpSocket;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::SystemTime;

use chrono::{DateTime, Datelike, Duration, Local, NaiveDate, NaiveDateTime, NaiveTime};
use serde_json::{json, Value};

pub const KINDS: [&str; 3] = ["fotos", "archivos", "para-iphone"];
const LISTS: [&str; 7] = ["tasks", "events", "reminders", "schedule", "exams", "grades", "absences"];

pub struct Store {
    pub root: PathBuf,
    pub code: String,
    ics: Option<PathBuf>,
    lock: Mutex<()>,
}

pub struct Entry {
    pub name: String,
    pub size: u64,
    pub path: PathBuf,
}

pub fn home() -> PathBuf {
    PathBuf::from(std::env::var_os("HOME").unwrap_or_else(|| ".".into()))
}

/// Carpeta de datos y calendario, con sus variables para cambiarlos.
pub fn default_paths() -> (PathBuf, PathBuf) {
    let pick = |name: &str, fallback: &str| {
        std::env::var_os(name).map(PathBuf::from).unwrap_or_else(|| home().join(fallback))
    };
    (pick("URANIO_DIR", "Uranio"), pick("URANIO_ICS", ".calendars/uranio.ics"))
}

pub fn lan_address() -> String {
    // No envía nada: solo sirve para elegir la interfaz de salida.
    UdpSocket::bind("0.0.0.0:0")
        .and_then(|socket| socket.connect("10.255.255.255:1").and_then(|_| socket.local_addr()))
        .map(|address| address.ip().to_string())
        .unwrap_or_else(|_| "127.0.0.1".into())
}

fn private_file(path: &Path, content: &[u8]) -> io::Result<()> {
    let temporary = path.with_extension(format!("tmp{}", std::process::id()));
    let mut file = OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(&temporary)?;
    file.write_all(content)?;
    fs::rename(temporary, path)
}

fn new_code() -> io::Result<String> {
    const ALPHABET: &[u8] = b"abcdefghjkmnpqrstuvwxyz23456789";
    let mut random = File::open("/dev/urandom")?;
    let mut code = String::new();
    let mut byte = [0u8];
    while code.len() < 12 {
        random.read_exact(&mut byte)?;
        if byte[0] < 248 {
            code.push(ALPHABET[byte[0] as usize % ALPHABET.len()] as char);
        }
    }
    Ok(code)
}

pub fn clean_name(name: &str) -> String {
    let name = name.replace('\\', "/");
    let name: String = name.rsplit('/').next().unwrap_or("").chars().filter(|c| !c.is_control()).collect();
    let name = name.trim_start_matches('.');
    let (stem, suffix) = split_name(name);
    let stem: String = stem.chars().take(60).collect();
    let suffix: String = suffix.chars().take(20).collect();
    let clean = stem + &suffix;
    if clean.is_empty() { "archivo".into() } else { clean }
}

fn split_name(name: &str) -> (&str, &str) {
    match name.rfind('.') {
        Some(index) if index > 0 => name.split_at(index),
        _ => (name, ""),
    }
}

impl Store {
    pub fn open(root: PathBuf, ics: Option<PathBuf>) -> io::Result<Store> {
        for kind in KINDS {
            fs::create_dir_all(root.join(kind))?;
        }
        let file = root.join(".codigo");
        // `create_new` evita que la app y el servicio escriban dos códigos distintos.
        if let Ok(mut new) = OpenOptions::new().write(true).create_new(true).mode(0o600).open(&file) {
            new.write_all(new_code()?.as_bytes())?;
        }
        let code = fs::read_to_string(&file)?.trim().to_string();
        if code.is_empty() {
            return Err(io::Error::other("el archivo .codigo está vacío"));
        }
        Ok(Store { root, code, ics, lock: Mutex::new(()) })
    }

    fn state_file(&self) -> PathBuf {
        self.root.join(".estado.json")
    }

    pub fn state(&self) -> Value {
        fs::read(self.state_file())
            .ok()
            .and_then(|bytes| serde_json::from_slice::<Value>(&bytes).ok())
            .filter(Value::is_object)
            .unwrap_or_else(|| json!({}))
    }

    /// Cambia cuando llega algo nuevo: la app lo usa para redibujarse.
    pub fn stamp(&self) -> Vec<Option<SystemTime>> {
        let changed = |path: PathBuf| fs::metadata(path).and_then(|m| m.modified()).ok();
        std::iter::once(self.state_file())
            .chain(KINDS.iter().map(|kind| self.root.join(kind)))
            .map(changed)
            .collect()
    }

    /// Cada lista que llega sustituye a la anterior; las ausentes se conservan.
    pub fn merge(&self, data: &Value) -> io::Result<()> {
        {
            let _guard = self.lock.lock().unwrap_or_else(|e| e.into_inner());
            let mut state = self.state();
            for key in LISTS {
                if let Some(list) = data.get(key).and_then(Value::as_array) {
                    state[key] = list.iter().filter(|x| x.is_object()).cloned().collect();
                }
            }
            state["syncedAt"] = json!(Local::now().timestamp());
            private_file(&self.state_file(), state.to_string().as_bytes())?;
        }
        self.export_calendar()
    }

    /// Deja el calendario donde lo lee el dynamic notch.
    pub fn export_calendar(&self) -> io::Result<()> {
        let Some(path) = &self.ics else { return Ok(()) };
        let _guard = self.lock.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(folder) = path.parent() {
            fs::create_dir_all(folder)?;
        }
        private_file(path, calendar_ics(&self.state(), Local::now().naive_local()).as_bytes())
    }

    /// Archivos de una carpeta, el más reciente primero.
    pub fn listing(&self, kind: &str) -> Vec<Entry> {
        let Ok(folder) = fs::read_dir(self.root.join(kind)) else { return Vec::new() };
        let mut found: Vec<(SystemTime, Entry)> = folder
            .flatten()
            .filter_map(|item| {
                let meta = item.metadata().ok().filter(|m| m.is_file())?;
                let name = item.file_name().into_string().ok().filter(|n| !n.starts_with('.'))?;
                let time = meta.modified().unwrap_or(SystemTime::UNIX_EPOCH);
                Some((time, Entry { name, size: meta.len(), path: item.path() }))
            })
            .collect();
        found.sort_by(|a, b| b.0.cmp(&a.0));
        found.into_iter().map(|(_, entry)| entry).collect()
    }

    pub fn find(&self, kind: &str, name: &str) -> Option<PathBuf> {
        if !KINDS.contains(&kind) || name.is_empty() || name.starts_with('.') || name.contains('/') {
            return None;
        }
        let path = self.root.join(kind).join(name);
        path.is_file().then_some(path)
    }

    /// Guarda sin pisar lo que ya existe; una subida cortada no deja nada.
    pub fn save(&self, kind: &str, name: &str, source: &mut dyn Read, length: u64) -> io::Result<String> {
        let folder = self.root.join(kind);
        let unique = SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map_or(0, |d| d.as_nanos());
        let partial = folder.join(format!(".parcial-{}-{unique}", std::process::id()));
        let result = (|| {
            let mut out = File::create(&partial)?;
            if io::copy(&mut source.take(length), &mut out)? != length {
                return Err(io::Error::other("subida incompleta"));
            }
            let _guard = self.lock.lock().unwrap_or_else(|e| e.into_inner());
            let clean = clean_name(name);
            let (stem, suffix) = split_name(&clean);
            let mut target = folder.join(&clean);
            let mut number = 2;
            while target.exists() {
                target = folder.join(format!("{stem} ({number}){suffix}"));
                number += 1;
            }
            fs::rename(&partial, &target)?;
            Ok(target.file_name().unwrap_or_default().to_string_lossy().into_owned())
        })();
        let _ = fs::remove_file(&partial);
        result
    }
}

/// Fecha ISO del iPhone -> hora local sin zona.
pub fn local_time(text: &str) -> Option<NaiveDateTime> {
    DateTime::parse_from_rfc3339(text)
        .map(|moment| moment.with_timezone(&Local).naive_local())
        .ok()
        .or_else(|| NaiveDateTime::parse_from_str(text, "%Y-%m-%dT%H:%M:%S").ok())
}

pub fn list<'a>(state: &'a Value, key: &str) -> &'a [Value] {
    state.get(key).and_then(Value::as_array).map_or(&[], Vec::as_slice)
}

pub fn text<'a>(item: &'a Value, key: &str) -> &'a str {
    item.get(key).and_then(Value::as_str).unwrap_or("")
}

pub fn flag(item: &Value, key: &str) -> bool {
    item.get(key).and_then(Value::as_bool).unwrap_or(false)
}

/// Calendario del iPhone donde Peta apunta los entrenos.
pub const PETA: &str = "Peta";

/// Eventos en orden y sin repetidos. Si Peta mueve una sesión ya empezada deja la hora
/// vieja en el calendario: de cada sesión del día vale la última.
pub fn events(state: &Value) -> Vec<(NaiveDateTime, NaiveDateTime, &Value)> {
    let mut found: Vec<(NaiveDateTime, NaiveDateTime, &Value)> = list(state, "events")
        .iter()
        .filter_map(|e| Some((local_time(text(e, "start"))?, local_time(text(e, "end"))?, e)))
        .collect();
    found.sort_by_key(|e| (e.0, e.1));
    let replaced = |index: usize| {
        let (start, _, event) = found[index];
        let peta = text(event, "calendar") == PETA;
        found[index + 1..].iter().any(|(other, _, e)| {
            text(e, "title") == text(event, "title") && text(e, "calendar") == text(event, "calendar")
                && (*other == start || peta && other.date() == start.date())
        })
    };
    (0..found.len()).filter(|&index| !replaced(index)).map(|index| found[index]).collect()
}

/// (inicio, fin, título) de los próximos 14 días: clases, exámenes, entregas y calendario.
pub fn calendar_events(state: &Value, now: NaiveDateTime) -> Vec<(NaiveDateTime, NaiveDateTime, String)> {
    let horizon = now + Duration::days(14);
    let mut found = Vec::new();
    let mut add = |start: NaiveDateTime, end: NaiveDateTime, title: String| {
        if end > now && start < horizon {
            let title: String = title.split_whitespace().collect::<Vec<_>>().join(" ").chars().take(80).collect();
            found.push((start, end, title));
        }
    };
    let at = |day: NaiveDate, time: &str| NaiveTime::parse_from_str(time, "%H:%M").ok().map(|t| day.and_time(t));

    let exams = list(state, "exams");
    for offset in 0..14 {
        let day = now.date() + Duration::days(offset);
        let key = day.format("%Y-%m-%d").to_string();
        if exams.iter().any(|exam| text(exam, "date") == key) {
            continue; // en día de examen no hay horario regular
        }
        let weekday = i64::from(day.weekday().number_from_monday());
        for block in list(state, "schedule") {
            if block.get("day").and_then(Value::as_i64) != Some(weekday) || flag(block, "isBreak") {
                continue;
            }
            if let (Some(start), Some(end)) = (at(day, text(block, "start")), at(day, text(block, "end"))) {
                let room = text(block, "room");
                let subject = text(block, "subject");
                let title = if room.is_empty() { subject.to_string() } else { format!("{subject} · {room}") };
                add(start, end, title);
            }
        }
    }
    for exam in exams {
        let day = NaiveDate::parse_from_str(text(exam, "date"), "%Y-%m-%d").ok();
        if let Some(start) = day.and_then(|day| at(day, text(exam, "time"))) {
            add(start, start + Duration::hours(1), format!("Examen: {}", text(exam, "subject")));
        }
    }
    for task in list(state, "tasks") {
        if let (false, Some(due)) = (flag(task, "done"), local_time(text(task, "due"))) {
            add(due, due + Duration::minutes(15), format!("Entrega: {}", text(task, "title")));
        }
    }
    for (start, end, event) in events(state) {
        if !flag(event, "allDay") {
            add(start, end, text(event, "title").to_string());
        }
    }
    found.sort();
    found
}

pub fn calendar_ics(state: &Value, now: NaiveDateTime) -> String {
    let stamp = "%Y%m%dT%H%M%S"; // hora local flotante, como la lee el notch
    let mut lines = vec!["BEGIN:VCALENDAR".to_string(), "VERSION:2.0".into(), "PRODID:-//Uranio//ES".into()];
    for (index, (start, end, title)) in calendar_events(state, now).into_iter().enumerate() {
        lines.extend([
            "BEGIN:VEVENT".to_string(),
            format!("UID:uranio-{index}-{}", start.format(stamp)),
            format!("SUMMARY:{title}"),
            format!("DTSTART:{}", start.format(stamp)),
            format!("DTEND:{}", end.format(stamp)),
            "END:VEVENT".to_string(),
        ]);
    }
    lines.push("END:VCALENDAR".into());
    lines.join("\r\n") + "\r\n"
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn calendar_skips_classes_on_exam_days_and_bad_data() {
        let now = NaiveDateTime::parse_from_str("2030-03-04T06:00:00", "%Y-%m-%dT%H:%M:%S").unwrap(); // lunes
        let state = json!({
            "schedule": [{"day": 1, "start": "7:00", "end": "7:50", "subject": "A"},
                         {"day": 2, "start": "7:00", "end": "7:50", "subject": "B"}],
            "exams": [{"date": "2030-03-05", "time": "09:00", "subject": "C"}, {"date": "mal"}],
            "tasks": [{"title": "D", "due": "2030-03-04T12:00:00"}, {"title": "E", "due": "nunca"}]
        });
        let titles: Vec<String> = calendar_events(&state, now).into_iter().map(|e| e.2).collect();
        // El martes de examen no hay B; el siguiente sí.
        assert_eq!(titles, ["A", "Entrega: D", "Examen: C", "A", "B"]);
    }

    #[test]
    fn a_moved_workout_counts_once() {
        let event = |calendar: &str, title: &str, hour: u32| json!({
            "calendar": calendar, "title": title,
            "start": format!("2030-03-04T{hour}:00:00"), "end": format!("2030-03-04T{}:00:00", hour + 1)
        });
        let state = json!({ "events": [event("Peta", "Peta: A", 12), event("Peta", "Peta: A", 13),
                                       event("Casa", "Cita", 12), event("Casa", "Cita", 15), event("Casa", "Cita", 15)] });
        let hours: Vec<String> = events(&state).iter().map(|e| e.0.format("%H").to_string()).collect();
        assert_eq!(hours, ["12", "13", "15"]);
    }

    #[test]
    fn names_cannot_escape_the_folder() {
        assert_eq!(clean_name("../../.ssh/clave"), "clave");
        assert_eq!(clean_name("..\\..\\a\nb.txt"), "ab.txt");
        assert_eq!(clean_name("..."), "archivo");
    }
}

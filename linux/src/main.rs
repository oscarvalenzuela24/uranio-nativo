//! Uranio en la PC. `uranio` abre la app; `uranio --servidor` solo recibe al iPhone.

mod draw;
mod glass;
mod pages;
mod server;
mod store;
mod ui;

use std::process::ExitCode;
use std::sync::Arc;
use std::thread;

use store::Store;

fn main() -> ExitCode {
    let (root, ics) = store::default_paths();
    let store = match Store::open(root, Some(ics)) {
        Ok(store) => Arc::new(store),
        Err(error) => {
            eprintln!("No se pudo abrir la carpeta de Uranio: {error}");
            return ExitCode::FAILURE;
        }
    };
    let server = server::bind(&format!("0.0.0.0:{}", server::PORT));

    if std::env::args().any(|argument| argument == "--servidor") {
        let Some(server) = server else {
            eprintln!("El puerto {} ya está ocupado.", server::PORT);
            return ExitCode::FAILURE;
        };
        server::run(server, store);
        return ExitCode::SUCCESS;
    }

    // El renderizador OpenGL de GTK comparte bien el lienzo con nuestro shader.
    if std::env::var_os("GSK_RENDERER").is_none() {
        // SAFETY: todavía no hay más hilos leyendo el entorno.
        unsafe { std::env::set_var("GSK_RENDERER", "gl") };
    }

    // Si el servicio ya está corriendo, el puerto está ocupado y basta con la ventana.
    if let Some(server) = server {
        let shared = store.clone();
        thread::spawn(move || server::run(server, shared));
    }
    ui::run(store);
    ExitCode::SUCCESS
}

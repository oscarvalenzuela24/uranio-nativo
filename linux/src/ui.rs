//! La ventana: una sola superficie oscura y translúcida, con barra lateral y página.
//! El desenfoque de lo que hay detrás lo pone el compositor.

use std::cell::{Cell, RefCell};
use std::path::PathBuf;
use std::rc::Rc;
use std::sync::Arc;

use chrono::{Local, Timelike};
use gtk4::prelude::*;
use gtk4::{gdk, glib};
use serde_json::{json, Value};

use crate::draw::Stage;
use crate::pages::{self, column, date_name, label, row_box, tag, Context, COLORS};
use crate::store::Store;

const PAGES: [(&str, &str); 5] = [
    ("Inicio", "go-home-symbolic"),
    ("Tareas", "object-select-symbolic"),
    ("Escuela", "x-office-calendar-symbolic"),
    ("Agenda", "alarm-symbolic"),
    ("Compartir", "folder-symbolic"),
];
const INTRO: f64 = 0.28; // segundos que tarda en entrar una página
/// Por debajo de este ancho la barra lateral se queda en iconos.
const NARROW: i32 = 860;
const OPACITY: f64 = 0.74;

const CSS: &str = "
window { background: transparent; color: #eceef2; font-family: 'SF Pro Text', 'SF Pro Display', Inter, sans-serif; font-size: 13px; }
label { color: #eceef2; }
label.muted { color: rgba(236,238,242,.56); font-size: 12px; }
label.faint { color: rgba(236,238,242,.34); font-size: 12px; }
label.title { font-size: 24px; font-weight: 700; letter-spacing: -.4px; }
label.section { font-size: 13px; font-weight: 600; }
label.hero { font-size: 34px; font-weight: 700; letter-spacing: -.9px; }
label.count { font-size: 46px; font-weight: 300; letter-spacing: -1.6px; font-feature-settings: 'tnum'; }
label.number { font-size: 26px; font-weight: 600; letter-spacing: -.6px; font-feature-settings: 'tnum'; }
label.strong { font-weight: 600; }
label.num { font-feature-settings: 'tnum'; }
label.brand { font-size: 15px; font-weight: 700; letter-spacing: -.2px; }
label.badge { font-size: 11px; font-weight: 600; color: rgba(236,238,242,.56); font-feature-settings: 'tnum'; }
label.red { color: #f4849a; }
label.amber { color: #efbb72; }
label.green { color: #86d4a6; }
label.accent { color: #8db6ff; }
label selection { background: rgba(141,182,255,.32); color: #fff; }

.side { padding: 26px 12px 14px 12px; background: rgba(0,0,0,.20); border-right: 1px solid rgba(255,255,255,.06); }
.head { padding: 30px 36px 14px 36px; }
.section-head { min-height: 24px; }
.page { padding: 10px 36px 40px 36px; }
.rule { min-height: 1px; background: rgba(255,255,255,.075); }
.bar { min-width: 3px; border-radius: 3px; }
.dot { min-width: 7px; min-height: 7px; border-radius: 7px; }
.panel { background: rgba(255,255,255,.035); border: 1px solid rgba(255,255,255,.065); border-radius: 12px; padding: 16px 18px; }
.line { padding: 10px 0; border-bottom: 1px solid rgba(255,255,255,.06); }
.line.last { border-bottom-color: transparent; }
.block { border-radius: 8px; padding: 8px 10px; background: rgba(255,255,255,.04); }
.block.live { background: rgba(141,182,255,.20); }
.drop { border: 1px dashed rgba(255,255,255,.18); border-radius: 12px; padding: 20px 18px; }
.drop:drop(active) { border-color: #8db6ff; background: rgba(141,182,255,.10); }

button { background: transparent; border: none; box-shadow: none; outline-color: rgba(141,182,255,.7); color: #eceef2; border-radius: 8px; padding: 6px 12px; min-height: 20px;
         transition: background 120ms ease; }
button:hover { background: rgba(255,255,255,.06); }
button:active { background: rgba(255,255,255,.10); }
button.nav { padding: 8px 10px; border-radius: 8px; }
button.nav image { opacity: .62; }
button.nav label { font-weight: 500; }
button.nav:checked { background: rgba(255,255,255,.095); }
button.nav:checked image { opacity: 1; color: #8db6ff; }
button.quiet { padding: 6px 8px; }
button.quiet image { opacity: .55; }
button.row { padding: 0; border-radius: 0; background: transparent; }
button.row:hover label.strong { color: #8db6ff; }
button.day { padding: 12px 10px; border-radius: 0; border-left: 1px solid rgba(255,255,255,.06); }
button.day.first { border-left-color: transparent; }
button.day.today { background: rgba(141,182,255,.09); border-radius: 10px; border-left-color: transparent; }
button.day.after { border-left-color: transparent; }
button.chip { background: rgba(255,255,255,.07); font-weight: 500; }
button.chip:hover { background: rgba(255,255,255,.12); }
button.more { padding: 0; font-weight: 500; }
button.more label { color: #8db6ff; }
button.more:hover { background: transparent; }
button.more:hover label { color: #b6d0ff; }
button.segment { padding: 5px 13px; border-radius: 7px; font-weight: 500; }
button.segment label { color: rgba(236,238,242,.62); }
button.segment:checked { background: rgba(255,255,255,.13); }
button.segment:checked label { color: #fff; }
.segments { background: rgba(255,255,255,.05); border-radius: 9px; padding: 2px; }
button.solid { background: #eceef2; font-weight: 600; padding: 7px 16px; }
button.solid label { color: #14161b; }
button.solid:hover { background: #fff; }
button.thumb { padding: 0; border-radius: 10px; }
entry { background: rgba(255,255,255,.05); border: 1px solid transparent; border-radius: 9px; color: #eceef2; box-shadow: none; outline: none; padding: 3px 10px; min-height: 26px; }
entry:focus-within { border-color: rgba(141,182,255,.6); }
popover > contents { background: rgba(27,29,35,.98); border: 1px solid rgba(255,255,255,.10); border-radius: 14px; padding: 16px; box-shadow: 0 16px 40px rgba(0,0,0,.45); }
popover > arrow { background: transparent; border: none; }
tooltip { background: rgba(27,29,35,.98); border: 1px solid rgba(255,255,255,.10); border-radius: 8px; }
scale trough { background: rgba(255,255,255,.12); min-height: 4px; border-radius: 4px; }
scale highlight { background: #8db6ff; border-radius: 4px; }
scale slider { margin: -6px; background: #fff; min-width: 16px; min-height: 16px; border-radius: 16px; box-shadow: 0 1px 4px rgba(0,0,0,.4); }
scale marks, scale marks label { color: rgba(236,238,242,.45); font-size: 10px; }
progressbar trough { background: rgba(255,255,255,.09); min-height: 4px; min-width: 4px; border-radius: 4px; border: none; }
progressbar progress { background: #8db6ff; min-height: 4px; min-width: 4px; border-radius: 4px; border: none; }
progressbar.green progress { background: #86d4a6; }
progressbar.amber progress { background: #efbb72; }
progressbar.red progress { background: #f4849a; }
expander title { font-weight: 600; }
picture.thumb { border-radius: 10px; }
scrollbar { background: transparent; }
scrollbar slider { background: rgba(255,255,255,.18); min-width: 5px; }
";

struct Shell {
    store: Arc<Store>,
    window: gtk4::ApplicationWindow,
    nav: RefCell<Vec<(gtk4::ToggleButton, gtk4::Label)>>,
    /// Los textos de la barra lateral, que se esconden en ventanas estrechas.
    words: RefCell<Vec<gtk4::Widget>>,
    side: RefCell<Option<gtk4::Box>>,
    scroll: gtk4::ScrolledWindow,
    page: Cell<usize>,
    title: gtk4::Label,
    status: gtk4::Label,
    signal: gtk4::Box,
    tint: gtk4::CssProvider,
    settings: RefCell<Value>,
    seen: RefCell<String>,
    filter: Rc<Cell<usize>>,
    query: Rc<RefCell<String>>,
}

pub fn run(store: Arc<Store>) {
    let app = gtk4::Application::builder().application_id("com.uranio.Uranio").build();
    app.connect_activate(move |app| match app.active_window() {
        Some(window) => window.present(),
        None => build(app, store.clone()),
    });
    app.run_with_args::<&str>(&[]);
}

fn settings_file() -> PathBuf {
    glib::user_config_dir().join("uranio/ajustes.json")
}

impl Shell {
    fn opacity(&self) -> f64 {
        self.settings.borrow().get("opacidad").and_then(Value::as_f64).unwrap_or(OPACITY)
    }

    fn paint(&self) {
        self.tint.load_from_string(&format!(".surface {{ background: rgba(17,19,24,{:.2}); }}", self.opacity()));
    }

    /// Algo que, al cambiar, obliga a redibujar la página.
    fn key(&self) -> String {
        let now = Local::now();
        // Solo Inicio y Escuela cambian con el reloj.
        let clock = if matches!(self.page.get(), 0 | 2) { now.minute() } else { now.hour() };
        format!("{}|{clock}|{}|{:?}", self.page.get(), now.date_naive(), self.store.stamp())
    }

    fn render(self: &Rc<Self>, entering: bool) {
        *self.seen.borrow_mut() = self.key();
        let state = self.store.state();
        let index = self.page.get();
        let stage = Stage::default();
        stage.progress.set(if entering { 0.0 } else { 1.0 });
        let weak = Rc::downgrade(self);
        let context = Context {
            store: self.store.clone(),
            window: self.window.clone(),
            stage: stage.clone(),
            go: Rc::new(move |page| {
                if let Some(shell) = weak.upgrade() {
                    shell.go(page);
                }
            }),
            filter: self.filter.clone(),
            query: self.query.clone(),
        };
        let content = match index {
            0 => pages::home(&context, &state),
            1 => pages::tasks(&context, &state),
            2 => pages::school(&context, &state),
            3 => pages::agenda(&context, &state),
            _ => pages::files(&context, &state),
        };
        content.add_css_class("page");
        let position = self.scroll.vadjustment().value();
        self.scroll.set_child(Some(&content));
        let adjustment = self.scroll.vadjustment();
        glib::idle_add_local_once(move || adjustment.set_value(position));
        if entering {
            enter(&content, stage);
        }

        // En Inicio la fecha dice más que el nombre de la página.
        let date = date_name(Local::now().date_naive());
        self.title.set_label(&if index == 0 { date[..1].to_uppercase() + &date[1..] } else { PAGES[index].0.into() });
        for ((_, badge), count) in self.nav.borrow().iter().zip(pages::badges(&self.store, &state)) {
            badge.set_label(&if count == 0 { String::new() } else { count.to_string() });
        }
        let (text, color) = pages::sync_text(&state);
        self.status.set_label(&text);
        self.signal.set_css_classes(&["dot", &pages::color_class(color)]);
    }

    fn go(self: &Rc<Self>, index: usize) {
        for (page, (button, _)) in self.nav.borrow().iter().enumerate() {
            button.set_active(page == index);
        }
        if self.page.replace(index) != index {
            self.scroll.vadjustment().set_value(0.0);
            self.render(true);
        }
    }
}

/// La página aparece y sus gráficas crecen a la vez.
fn enter(content: &gtk4::Widget, stage: Stage) {
    content.set_opacity(0.0);
    let started = Cell::new(0i64);
    content.add_tick_callback(move |content, clock| {
        let now = clock.frame_time();
        if started.get() == 0 {
            started.set(now);
        }
        let elapsed = ((now - started.get()) as f64 / 1e6 / INTRO).min(1.0);
        let eased = 1.0 - (1.0 - elapsed).powi(3);
        stage.progress.set(eased);
        content.set_opacity(eased);
        for area in stage.areas.borrow().iter() {
            area.queue_draw();
        }
        if elapsed < 1.0 { glib::ControlFlow::Continue } else { glib::ControlFlow::Break }
    });
}

fn opacity_menu(shell: &Rc<Shell>) -> gtk4::MenuButton {
    let adjust = column(8);
    adjust.append(&label("Opacidad del fondo", "muted"));
    let scale = gtk4::Scale::with_range(gtk4::Orientation::Horizontal, 0.30, 1.0, 0.01);
    scale.set_value(shell.opacity());
    scale.set_size_request(230, -1);
    let weak = Rc::downgrade(shell);
    scale.connect_value_changed(move |scale| {
        let Some(shell) = weak.upgrade() else { return };
        shell.settings.borrow_mut()["opacidad"] = json!(scale.value());
        let file = settings_file();
        if let Some(folder) = file.parent() {
            let _ = std::fs::create_dir_all(folder);
        }
        let _ = std::fs::write(file, shell.settings.borrow().to_string());
        shell.paint();
    });
    adjust.append(&scale);
    let popover = gtk4::Popover::builder().child(&adjust).build();
    let menu = gtk4::MenuButton::builder().icon_name("preferences-system-symbolic").popover(&popover)
        .tooltip_text("Apariencia").css_classes(["quiet"]).build();
    menu.set_valign(gtk4::Align::Center);
    menu
}

fn sidebar(shell: &Rc<Shell>) -> gtk4::Widget {
    let side = column(2);
    side.add_css_class("side");
    side.set_width_request(200);
    shell.side.replace(Some(side.clone()));
    let brand = tag("Uranio", "brand");
    brand.set_margin_start(10);
    brand.set_margin_bottom(18);
    side.append(&brand);
    shell.words.borrow_mut().push(brand.upcast());

    for (index, (name, icon)) in PAGES.iter().enumerate() {
        let inner = row_box(11);
        inner.append(&gtk4::Image::from_icon_name(icon));
        let words = row_box(8);
        words.set_hexpand(true);
        let name_label = tag(name, "");
        name_label.set_hexpand(true);
        let badge = tag("", "badge");
        words.append(&name_label);
        words.append(&badge);
        inner.append(&words);
        shell.words.borrow_mut().push(words.upcast());
        let button = gtk4::ToggleButton::builder()
            .child(&inner)
            .tooltip_text(format!("{name} · Ctrl+{}", index + 1))
            .active(index == 0)
            .css_classes(["nav"])
            .build();
        let weak = Rc::downgrade(shell);
        button.connect_clicked(move |_| {
            if let Some(shell) = weak.upgrade() {
                shell.go(index);
            }
        });
        side.append(&button);
        shell.nav.borrow_mut().push((button, badge));
    }
    let space = column(0);
    space.set_vexpand(true);
    side.append(&space);

    // El QR se crea al abrir el menú: la dirección de la PC puede haber cambiado.
    let inner = row_box(11);
    shell.signal.set_valign(gtk4::Align::Center);
    shell.signal.set_margin_start(4);
    shell.signal.set_margin_end(5);
    inner.append(&shell.signal);
    let words = column(0);
    words.append(&tag("iPhone", "strong"));
    words.append(&shell.status);
    inner.append(&words);
    shell.words.borrow_mut().push(words.upcast());
    let link = gtk4::MenuButton::builder().child(&inner).tooltip_text("Vincular el iPhone")
        .direction(gtk4::ArrowType::Up).css_classes(["quiet"]).build();
    let store = shell.store.clone();
    link.set_create_popup_func(move |link| {
        link.set_popover(Some(&gtk4::Popover::builder().child(&pages::pair(&store)).build()));
    });
    side.append(&link);
    gtk4::WindowHandle::builder().child(&side).build().upcast()
}

fn header(shell: &Rc<Shell>) -> gtk4::Widget {
    let line = row_box(12);
    line.add_css_class("head");
    let words = column(2);
    words.set_hexpand(true);
    words.append(&shell.title);
    line.append(&words);
    line.append(&opacity_menu(shell));
    let close = gtk4::Button::builder().icon_name("window-close-symbolic").tooltip_text("Cerrar")
        .css_classes(["quiet"]).valign(gtk4::Align::Center).build();
    let window = shell.window.clone();
    close.connect_clicked(move |_| window.close());
    line.append(&close);
    gtk4::WindowHandle::builder().child(&line).build().upcast()
}

fn build(app: &gtk4::Application, store: Arc<Store>) {
    let display = gdk::Display::default().expect("sin pantalla");
    if let Some(settings) = gtk4::Settings::default() {
        // El diseño es propio: el tema del sistema no debe mezclarse.
        settings.set_gtk_theme_name(Some("Default"));
        settings.set_gtk_application_prefer_dark_theme(true);
    }
    let colors: String =
        COLORS.iter().map(|c| format!(".{} {{ background-color: {c}; }}\n", pages::color_class(c))).collect();
    let css = gtk4::CssProvider::new();
    css.load_from_string(&format!("{CSS}{colors}"));
    let tint = gtk4::CssProvider::new();
    for provider in [&css, &tint] {
        gtk4::style_context_add_provider_for_display(&display, provider, gtk4::STYLE_PROVIDER_PRIORITY_USER + 1);
    }

    let window = gtk4::ApplicationWindow::builder()
        .application(app)
        .title("Uranio")
        .decorated(false)
        .default_width(1240)
        .default_height(860)
        .build();
    let settings: Value = std::fs::read(settings_file())
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
        .filter(Value::is_object)
        .unwrap_or_else(|| json!({}));
    let shell = Rc::new(Shell {
        store,
        window: window.clone(),
        nav: RefCell::default(),
        words: RefCell::default(),
        side: RefCell::default(),
        scroll: gtk4::ScrolledWindow::builder()
            .hscrollbar_policy(gtk4::PolicyType::Never)
            .vexpand(true)
            .build(),
        page: Cell::new(0),
        title: label("", "title"),
        status: tag("", "muted"),
        signal: column(0),
        tint,
        settings: RefCell::new(settings),
        seen: RefCell::default(),
        filter: Rc::default(),
        query: Rc::default(),
    });
    shell.paint();

    let main = column(0);
    main.set_hexpand(true);
    main.append(&header(&shell));
    main.append(&shell.scroll);
    let content = row_box(0);
    content.add_css_class("surface");
    content.append(&sidebar(&shell));
    content.append(&main);
    window.set_child(Some(&content));

    // El ancho lo decide el compositor: la barra se adapta a lo que toque.
    let weak = Rc::downgrade(&shell);
    let wide = Cell::new(None);
    shell.scroll.hadjustment().connect_page_size_notify(move |_| {
        let Some(shell) = weak.upgrade() else { return };
        let roomy = shell.window.width() >= NARROW;
        if wide.replace(Some(roomy)) == Some(roomy) {
            return;
        }
        // Fuera del reparto de tamaños en curso.
        glib::idle_add_local_once(move || {
            for words in shell.words.borrow().iter() {
                words.set_visible(roomy);
            }
            if let Some(side) = shell.side.borrow().as_ref() {
                side.set_width_request(if roomy { 200 } else { -1 });
            }
        });
    });

    let keys = gtk4::EventControllerKey::new();
    let weak = Rc::downgrade(&shell);
    keys.connect_key_pressed(move |_, key, _, state| {
        let number = key.to_unicode().and_then(|c| c.to_digit(10)).filter(|n| (1..=PAGES.len() as u32).contains(n));
        match (weak.upgrade(), number, state.contains(gdk::ModifierType::CONTROL_MASK)) {
            (Some(shell), Some(number), true) => {
                shell.go(number as usize - 1);
                glib::Propagation::Stop
            }
            _ => glib::Propagation::Proceed,
        }
    });
    window.add_controller(keys);

    shell.render(true);
    window.present();
    // Sin un control enfocado de entrada, para que no salga marcado.
    gtk4::prelude::GtkWindowExt::set_focus(&window, None::<&gtk4::Widget>);

    // Lo que llegue del iPhone aparece solo.
    glib::timeout_add_seconds_local(2, move || {
        if !shell.window.is_visible() {
            return glib::ControlFlow::Break;
        }
        if *shell.seen.borrow() != shell.key() {
            shell.render(false);
        }
        glib::ControlFlow::Continue
    });
}

//! La ventana transparente: cristal de la GPU detrás y, encima, cabecera, páginas
//! y el muelle de pestañas.

use std::cell::{Cell, RefCell};
use std::path::PathBuf;
use std::rc::Rc;
use std::sync::Arc;

use chrono::{DateTime, Local, Timelike};
use gtk4::prelude::*;
use gtk4::{gdk, glib};
use serde_json::{json, Value};

use crate::draw::Stage;
use crate::glass::{Glass, Pane};
use crate::pages::{self, column, date_name, label, row_box, tag, Context, PALETTE};
use crate::store::Store;

const PAGES: [(&str, &str); 5] = [
    ("Inicio", "go-home-symbolic"),
    ("Tareas", "object-select-symbolic"),
    ("Escuela", "x-office-calendar-symbolic"),
    ("Agenda", "alarm-symbolic"),
    ("Compartir", "folder-symbolic"),
];
const INTRO: f64 = 0.55; // segundos que tarda en entrar una página

const CSS: &str = "
window { background: transparent; color: #f4f5fb; font-family: 'SF Pro Text', Inter, Cantarell, sans-serif; font-size: 13px; }
label { color: #f4f5fb; text-shadow: 0 1px 2px rgba(0,0,0,.35); }
label.muted { color: rgba(244,245,252,.80); font-size: 12px; }
label.over { font-size: 11px; font-weight: 800; letter-spacing: 1.4px; }
label.title { font-size: 26px; font-weight: 800; letter-spacing: -.4px; }
label.hero { font-size: 32px; font-weight: 800; letter-spacing: -.8px; }
label.number { font-size: 30px; font-weight: 800; letter-spacing: -.6px; }
label.clock { font-size: 24px; font-weight: 300; }
label.strong { font-weight: 700; }
label.heading { font-weight: 700; font-size: 15px; }
label.big-mark { font-size: 30px; }
label.logo { background: linear-gradient(135deg, #5aa9ff, #7b5cff); border-radius: 13px; padding: 5px 12px; font-weight: 900; font-size: 17px;
             box-shadow: inset 0 1px 0 rgba(255,255,255,.55), 0 4px 14px rgba(90,120,255,.5); }
label.pill { background: rgba(120,180,255,.22); color: #cfe4ff; border: 1px solid rgba(170,210,255,.30); border-radius: 20px; padding: 2px 10px; font-size: 11px; font-weight: 700; }
label.pill.red { background: rgba(255,92,133,.24); color: #ffd0da; border-color: rgba(255,140,170,.4); }
label.pill.amber { background: rgba(255,179,64,.22); color: #ffe0ad; border-color: rgba(255,200,120,.4); }
label.avatar { background: rgba(255,255,255,.09); border: 1px solid rgba(255,255,255,.14); border-radius: 13px; padding: 8px; font-weight: 800; }
.pill-bar { padding: 10px 16px; }
.dock { padding: 6px; }
.page { padding: 4px 18px 18px 18px; }
.card { padding: 18px 20px; }
.card.slim { padding: 10px 12px; }
.item { padding: 5px 2px; }
label.dot { font-size: 9px; }
label.over-soft { font-size: 11px; font-weight: 700; color: rgba(244,245,252,.62); }
label.faint { color: rgba(244,245,252,.38); font-size: 12px; }
label.entry { font-size: 12px; font-weight: 700; }
label.daynum { font-size: 22px; font-weight: 800; }
button.sensor { padding: 7px 12px; border-radius: 16px; }
button.day { padding: 9px 10px; border-radius: 16px; background: rgba(255,255,255,.04); }
button.day.today { background: rgba(111,180,255,.16); }
button.day:hover, button.sensor:hover { background: rgba(255,255,255,.12); }
.agenda-day { padding: 10px 0; border-top: 1px solid rgba(255,255,255,.08); }
label selection { background: rgba(111,180,255,.35); color: #fff; }
expander title { font-weight: 700; }
expander > box { margin-top: 12px; }
.block { border-radius: 14px; padding: 9px 11px; background: rgba(255,255,255,.07); border: 1px solid rgba(255,255,255,.09); border-left: 3px solid #6b7089; }
.block.live { background: rgba(255,255,255,.22); border-color: rgba(255,255,255,.55); }
.drop { border: 2px dashed rgba(255,255,255,.22); border-radius: 26px; margin: 2px; }
.drop:drop(active) { border-color: #6fb4ff; background: rgba(111,180,255,.14); }
button { background: transparent; border: none; box-shadow: none; outline-color: rgba(255,255,255,.6); color: #f4f5fb; border-radius: 22px; padding: 7px 13px; min-height: 20px;
         transition: all 220ms cubic-bezier(.2,.9,.3,1.3); }
button:hover { background: rgba(255,255,255,.10); }
button:active { transform: scale(.96); }
button.tile, button.tile:hover { padding: 0; background: transparent; border-radius: 26px; }
button.tile:hover { transform: translateY(-3px); }
button.plain { padding: 0 6px; border-radius: 16px; }
button.tab { padding: 10px 17px; border-radius: 22px; font-weight: 600; }
button.tab:checked, button.tab:checked:hover { background: transparent; }
button.tab label { text-shadow: none; }
button.chip { background: rgba(255,255,255,.09); border: 1px solid rgba(255,255,255,.16); }
button.chip:hover { background: rgba(255,255,255,.18); }
button.segment { background: rgba(255,255,255,.06); }
button.segment:checked { background: linear-gradient(135deg, #5aa9ff, #6d5cff); box-shadow: 0 4px 16px rgba(90,120,255,.45); }
button.solid { background: linear-gradient(135deg, #5aa9ff, #6d5cff); box-shadow: inset 0 1px 0 rgba(255,255,255,.4), 0 6px 18px rgba(90,120,255,.45); padding: 9px 20px; }
entry { background: rgba(255,255,255,.08); border: 1px solid rgba(255,255,255,.14); border-radius: 20px; color: #f4f5fb; box-shadow: none; padding: 4px 12px; }
popover > contents { background: rgba(24,26,40,.97); border: 1px solid rgba(255,255,255,.18); border-radius: 18px; padding: 14px; }
tooltip { background: rgba(18,20,32,.95); border: 1px solid rgba(255,255,255,.18); border-radius: 12px; }
scale trough { background: rgba(255,255,255,.14); min-height: 6px; border-radius: 6px; }
scale highlight { background: linear-gradient(90deg, #5aa9ff, #8b6bff); border-radius: 6px; }
scale slider { margin: -6px; background: #fff; min-width: 18px; min-height: 18px; border-radius: 18px; box-shadow: 0 2px 8px rgba(0,0,0,.45); }
scale marks, scale marks label { color: rgba(236,238,250,.55); font-size: 10px; }
progressbar trough { background: rgba(255,255,255,.12); min-height: 7px; border-radius: 7px; border: none; }
progressbar progress { background: #4aa3ff; min-height: 7px; border-radius: 7px; border: none; }
progressbar trough, progressbar progress { min-width: 4px; }
progressbar.green progress { background: #4ade80; }
progressbar.amber progress { background: #ffb340; }
progressbar.red progress { background: #ff5c85; }
picture.thumb { border-radius: 16px; }
scrollbar { background: transparent; }
";

/// Muelle: la cabeza va deprisa y la estela la alcanza, así la gota se estira.
#[derive(Default, Clone, Copy)]
struct Spring {
    x: f64,
    speed: f64,
}

impl Spring {
    fn step(&mut self, target: f64, stiffness: f64, damping: f64, dt: f64) -> bool {
        // En pasos pequeños para que no se dispare si un cuadro tarda.
        for _ in 0..4 {
            self.speed += ((target - self.x) * stiffness - self.speed * damping) * dt / 4.0;
            self.x += self.speed * dt / 4.0;
        }
        (self.x - target).abs() < 0.3 && self.speed.abs() < 2.0
    }
}

struct Shell {
    store: Arc<Store>,
    window: gtk4::ApplicationWindow,
    area: gtk4::GLArea,
    glass: RefCell<Option<Glass>>,
    bars: RefCell<Vec<gtk4::Widget>>,
    tabs: RefCell<Vec<gtk4::ToggleButton>>,
    scroll: gtk4::ScrolledWindow,
    /// El contenido (el `ScrolledWindow` lo envuelve en un `Viewport`).
    content: RefCell<Option<gtk4::Widget>>,
    page: Cell<usize>,
    stage: RefCell<Stage>,
    title: gtk4::Label,
    subtitle: gtk4::Label,
    clock: gtk4::Label,
    status: gtk4::Label,
    settings: RefCell<Value>,
    seen: RefCell<String>,
    mouse: Cell<(f32, f32)>,
    /// Posición y ancho de la gota: cabeza y estela.
    drop: Cell<[Spring; 4]>,
    started: Cell<i64>,
    ticking: Cell<bool>,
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
    fn bounds(&self, widget: &impl IsA<gtk4::Widget>) -> Option<[f32; 4]> {
        let r = widget.compute_bounds(&self.area)?;
        Some([r.x(), r.y(), r.width(), r.height()])
    }

    fn density(&self) -> f32 {
        self.settings.borrow().get("opacidad").and_then(Value::as_f64).unwrap_or(0.28) as f32
    }

    /// Junta los paneles que hay ahora mismo en pantalla.
    fn panes(&self) -> Vec<Pane> {
        let mut panes = Vec::new();
        let plain = |rect, radius, clip, alpha| Pane { rect, radius, clip, alpha, ..Pane::default() };
        for bar in self.bars.borrow().iter() {
            if let Some(rect) = self.bounds(bar) {
                panes.push(plain(rect, 30.0, None, 1.0));
            }
        }
        if let Some(rect) = self.tabs.borrow().first().and_then(|tab| self.bounds(tab)) {
            let [lead_x, lead_w, trail_x, trail_w] = self.drop.get().map(|s| s.x as f32);
            panes.push(Pane {
                rect: [lead_x, rect[1], lead_w, rect[3]],
                trail: [trail_x, rect[1] + 4.0, trail_w, rect[3] - 8.0],
                radius: 24.0,
                alpha: 1.0,
                accent: true,
                clip: None,
            });
        }
        if let (Some(view), Some(page)) = (self.bounds(&self.scroll), self.scroll.child()) {
            let alpha = self.stage.borrow().progress.get().min(1.0) as f32;
            let mut waiting = vec![page];
            while let Some(widget) = waiting.pop() {
                if widget.has_css_class("card") {
                    if let Some(rect) = self.bounds(&widget) {
                        panes.push(plain(rect, 26.0, Some(view), alpha));
                    }
                    continue;
                }
                let mut child = widget.first_child();
                while let Some(found) = child {
                    child = found.next_sibling();
                    waiting.push(found);
                }
            }
        }
        panes
    }

    /// Mueve la gota y la entrada de la página hasta que todo se asienta.
    fn animate(self: &Rc<Self>) {
        if self.ticking.replace(true) {
            return;
        }
        let weak = Rc::downgrade(self);
        let last = Cell::new(0i64);
        self.area.add_tick_callback(move |_, clock| {
            let Some(shell) = weak.upgrade() else { return glib::ControlFlow::Break };
            let now = clock.frame_time();
            let previous = last.replace(now);
            let dt = if previous == 0 { 1.0 / 60.0 } else { ((now - previous) as f64 / 1e6).min(0.05) };
            if shell.started.get() == 0 {
                shell.started.set(now);
            }

            let elapsed = ((now - shell.started.get()) as f64 / 1e6 / INTRO).min(1.0);
            let eased = 1.0 - (1.0 - elapsed).powi(3);
            let stage = shell.stage.borrow().clone();
            stage.progress.set(eased);
            if let Some(page) = shell.content.borrow().as_ref() {
                page.set_opacity(eased);
                page.set_margin_top(((1.0 - eased) * 28.0).round() as i32);
            }
            for area in stage.areas.borrow().iter() {
                area.queue_draw();
            }

            let mut settled = true;
            if let Some(rect) = shell.tabs.borrow().get(shell.page.get()).and_then(|tab| shell.bounds(tab)) {
                let (x, width) = (f64::from(rect[0]), f64::from(rect[2]));
                let mut drop = shell.drop.get();
                if drop[1].x == 0.0 {
                    drop = [x, width, x, width].map(|x| Spring { x, speed: 0.0 });
                }
                settled &= drop[0].step(x, 420.0, 30.0, dt);
                settled &= drop[1].step(width, 420.0, 30.0, dt);
                settled &= drop[2].step(x, 150.0, 21.0, dt);
                settled &= drop[3].step(width, 150.0, 21.0, dt);
                shell.drop.set(drop);
            } else {
                settled = false;
            }
            shell.area.queue_render();
            if settled && elapsed >= 1.0 {
                shell.ticking.set(false);
                return glib::ControlFlow::Break;
            }
            glib::ControlFlow::Continue
        });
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
        if entering {
            content.set_opacity(0.0);
        }
        self.stage.replace(stage);
        let position = self.scroll.vadjustment().value();
        self.scroll.set_child(Some(&content));
        self.content.replace(Some(content.clone()));
        let adjustment = self.scroll.vadjustment();
        glib::idle_add_local_once(move || adjustment.set_value(position));

        let hour = Local::now().hour();
        let greeting = if hour < 12 { "Buenos días" } else if hour < 19 { "Buenas tardes" } else { "Buenas noches" };
        self.title.set_label(if index == 0 { greeting } else { PAGES[index].0 });
        self.subtitle.set_label(&date_name(Local::now().date_naive()));
        let synced = state.get("syncedAt").and_then(Value::as_i64)
            .and_then(|t| DateTime::from_timestamp(t, 0))
            .map(|t| t.with_timezone(&Local).format("● iPhone %d/%m %H:%M").to_string());
        self.status.set_label(synced.as_deref().unwrap_or("○ Vincular iPhone"));
        if entering {
            self.started.set(0);
            self.animate();
        }
    }

    fn go(self: &Rc<Self>, index: usize) {
        for (page, button) in self.tabs.borrow().iter().enumerate() {
            button.set_active(page == index);
        }
        if self.page.replace(index) != index {
            self.scroll.vadjustment().set_value(0.0);
            self.render(true);
        }
    }

    fn tick_clock(&self) {
        self.clock.set_label(&Local::now().format("%H:%M").to_string());
    }
}

fn header(shell: &Rc<Shell>) -> gtk4::Widget {
    let bar = |children: &[&gtk4::Widget]| {
        let pill = row_box(12);
        pill.add_css_class("pill-bar");
        pill.set_valign(gtk4::Align::Center);
        for child in children {
            pill.append(*child);
        }
        shell.bars.borrow_mut().push(pill.clone().upcast());
        pill
    };
    let words = column(0);
    words.append(&shell.title);
    words.append(&shell.subtitle);
    let logo = tag("U", "logo");
    let left = bar(&[logo.upcast_ref(), words.upcast_ref()]);

    let adjust = column(8);
    adjust.append(&label("Opacidad del cristal", "muted"));
    let scale = gtk4::Scale::with_range(gtk4::Orientation::Horizontal, 0.15, 0.90, 0.01);
    scale.set_value(f64::from(shell.density()));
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
        shell.area.queue_render();
    });
    adjust.append(&scale);
    let popover = gtk4::Popover::builder().child(&adjust).build();
    let menu = gtk4::MenuButton::builder().icon_name("preferences-system-symbolic").popover(&popover).build();
    // El QR se crea al abrir el menú: la dirección de la PC puede haber cambiado.
    let link = gtk4::MenuButton::builder().child(&shell.status).tooltip_text("Vincular el iPhone").build();
    let store = shell.store.clone();
    link.set_create_popup_func(move |link| {
        link.set_popover(Some(&gtk4::Popover::builder().child(&pages::pair(&store)).build()));
    });
    let close = gtk4::Button::from_icon_name("window-close-symbolic");
    let window = shell.window.clone();
    close.connect_clicked(move |_| window.close());
    let right = bar(&[link.upcast_ref(), shell.clock.upcast_ref(), menu.upcast_ref(), close.upcast_ref()]);

    let line = row_box(16);
    line.set_margin_start(18);
    line.set_margin_end(18);
    line.set_margin_top(28); // deja libre el notch
    line.set_margin_bottom(12);
    left.set_hexpand(true);
    left.set_halign(gtk4::Align::Start);
    line.append(&left);
    line.append(&right);
    gtk4::WindowHandle::builder().child(&line).build().upcast()
}

fn dock(shell: &Rc<Shell>) -> gtk4::Box {
    let dock = row_box(4);
    dock.add_css_class("dock");
    dock.set_halign(gtk4::Align::Center);
    dock.set_margin_top(10);
    dock.set_margin_bottom(16);
    for (index, (name, icon)) in PAGES.iter().enumerate() {
        let inner = row_box(8);
        inner.append(&gtk4::Image::from_icon_name(icon));
        inner.append(&gtk4::Label::new(Some(name)));
        let button = gtk4::ToggleButton::builder()
            .child(&inner)
            .tooltip_text(format!("Ctrl+{}", index + 1))
            .active(index == 0)
            .build();
        button.add_css_class("tab");
        let weak = Rc::downgrade(shell);
        button.connect_clicked(move |_| {
            if let Some(shell) = weak.upgrade() {
                shell.go(index);
            }
        });
        dock.append(&button);
        shell.tabs.borrow_mut().push(button);
    }
    shell.bars.borrow_mut().push(dock.clone().upcast());
    dock
}

fn connect_glass(shell: &Rc<Shell>) {
    let weak = Rc::downgrade(shell);
    shell.area.connect_realize(move |area| {
        let Some(shell) = weak.upgrade() else { return };
        area.make_current();
        let es = area.context().is_some_and(|context| context.uses_es());
        match Glass::new(es) {
            Ok(glass) => *shell.glass.borrow_mut() = Some(glass),
            Err(error) => eprintln!("cristal no disponible: {error}"),
        }
        // Tras cada reacomodo (tamaño, desplazamiento, contenido) los paneles se recalculan.
        if let Some(clock) = area.frame_clock() {
            let weak = Rc::downgrade(&shell);
            clock.connect_layout(move |_| {
                if let Some(shell) = weak.upgrade() {
                    shell.area.queue_render();
                }
            });
        }
    });
    let weak = Rc::downgrade(shell);
    shell.area.connect_render(move |area, _| {
        if let Some(shell) = weak.upgrade()
            && let Some(glass) = shell.glass.borrow().as_ref()
        {
            let scale = area.native().and_then(|n| n.surface()).map_or(f64::from(area.scale_factor()), |s| s.scale());
            let pixels = |size: i32| (f64::from(size) * scale).round() as i32;
            glass.draw((pixels(area.width()), pixels(area.height())), scale as f32, shell.mouse.get(),
                       shell.density(), &shell.panes());
        }
        glib::Propagation::Stop
    });
}

fn build(app: &gtk4::Application, store: Arc<Store>) {
    let display = gdk::Display::default().expect("sin pantalla");
    if let Some(settings) = gtk4::Settings::default() {
        // El diseño es propio: el tema del sistema no debe mezclarse.
        settings.set_gtk_theme_name(Some("Default"));
        settings.set_gtk_application_prefer_dark_theme(true);
    }
    let subjects: String =
        PALETTE.iter().enumerate().map(|(i, c)| format!(".block.c{i} {{ border-left-color: {c}; }}\n")).collect();
    let css = gtk4::CssProvider::new();
    css.load_from_string(&format!("{CSS}{subjects}"));
    gtk4::style_context_add_provider_for_display(&display, &css, gtk4::STYLE_PROVIDER_PRIORITY_USER + 1);

    let window = gtk4::ApplicationWindow::builder()
        .application(app)
        .title("Uranio")
        .decorated(false)
        .default_width(1180)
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
        area: gtk4::GLArea::new(),
        glass: RefCell::new(None),
        bars: RefCell::new(Vec::new()),
        tabs: RefCell::new(Vec::new()),
        scroll: gtk4::ScrolledWindow::builder()
            .hscrollbar_policy(gtk4::PolicyType::Never)
            .vexpand(true)
            .build(),
        content: RefCell::new(None),
        page: Cell::new(0),
        stage: RefCell::new(Stage::default()),
        title: label("", "title"),
        subtitle: label("", "muted"),
        clock: tag("", "clock"),
        status: tag("", "muted"),
        settings: RefCell::new(settings),
        seen: RefCell::new(String::new()),
        mouse: Cell::new((-4000.0, -4000.0)),
        drop: Cell::new([Spring::default(); 4]),
        started: Cell::new(0),
        ticking: Cell::new(false),
        filter: Rc::default(),
        query: Rc::default(),
    });

    let content = column(0);
    content.append(&header(&shell));
    content.append(&shell.scroll);
    content.append(&dock(&shell));

    // El cristal va debajo; los widgets mandan en el tamaño.
    let overlay = gtk4::Overlay::new();
    overlay.set_child(Some(&shell.area));
    overlay.add_overlay(&content);
    overlay.set_measure_overlay(&content, true);
    window.set_child(Some(&overlay));

    let motion = gtk4::EventControllerMotion::new();
    motion.set_propagation_phase(gtk4::PropagationPhase::Capture);
    let weak = Rc::downgrade(&shell);
    motion.connect_motion(move |_, x, y| {
        if let Some(shell) = weak.upgrade() {
            shell.mouse.set((x as f32, y as f32));
            shell.area.queue_render();
        }
    });
    let weak = Rc::downgrade(&shell);
    motion.connect_leave(move |_| {
        if let Some(shell) = weak.upgrade() {
            shell.mouse.set((-4000.0, -4000.0));
            shell.area.queue_render();
        }
    });
    overlay.add_controller(motion);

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

    connect_glass(&shell);
    shell.tick_clock();
    shell.render(true);
    window.present();

    // Lo que llegue del iPhone aparece solo.
    let timer = shell.clone();
    glib::timeout_add_seconds_local(2, move || {
        if !timer.window.is_visible() {
            return glib::ControlFlow::Break;
        }
        timer.tick_clock();
        if *timer.seen.borrow() != timer.key() {
            timer.render(false);
        }
        glib::ControlFlow::Continue
    });
}

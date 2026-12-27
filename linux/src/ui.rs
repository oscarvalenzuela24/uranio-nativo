//! La ventana: barra de arriba, barra lateral, panel de cristal y pestañas abajo.

use std::cell::{Cell, RefCell};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::rc::Rc;
use std::sync::Arc;
use std::thread;

use chrono::{DateTime, Datelike, Duration, Local, NaiveDate, NaiveDateTime, Timelike};
use gtk4::prelude::*;
use gtk4::{gdk, gio, glib};
use serde_json::{json, Value};

use crate::glass::Backdrop;
use crate::server::PORT;
use crate::store::{self, flag, list, local_time, text, Store};

const PAGES: [(&str, &str); 6] = [
    ("Inicio", "go-home-symbolic"),
    ("Tareas", "object-select-symbolic"),
    ("Escuela", "x-office-calendar-symbolic"),
    ("Agenda", "alarm-symbolic"),
    ("Archivos", "folder-symbolic"),
    ("Vincular", "phone-symbolic"),
];
const DAYS: [&str; 7] = ["lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"];
const MONTHS: [&str; 12] = ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto",
                            "septiembre", "octubre", "noviembre", "diciembre"];
/// Los mismos colores que en el iPhone, en tonos que se leen sobre claro.
const PALETTE: [&str; 8] = ["#1668d6", "#8e44c9", "#d6335a", "#c76f00", "#1f8f4e", "#12829c", "#4b49b8", "#9a7b00"];

const CSS: &str = "
window { background: #6d5846; color: #16233f; font-family: 'SF Pro Text', Inter, Cantarell, sans-serif; font-size: 13px; }
label { color: #16233f; }
label.muted { color: rgba(22,35,63,.66); font-size: 12px; }
label.over { color: rgba(22,35,63,.60); font-size: 12px; }
label.title { font-size: 27px; font-weight: 700; }
label.big { font-size: 34px; font-weight: 800; }
label.number { font-size: 23px; font-weight: 800; }
label.strong { font-weight: 700; }
label.heading { font-weight: 700; font-size: 14px; }
label.logo { background: #1f5fd6; color: #fff; border-radius: 9px; padding: 3px 9px; font-weight: 800; }
label.pill { background: rgba(31,95,214,.14); color: #1b51b5; border-radius: 20px; padding: 2px 9px; font-size: 11px; font-weight: 700; }
label.pill.red { background: rgba(196,35,35,.14); color: #a81f1f; }
label.pill.green { background: rgba(31,143,78,.16); color: #14693a; }
.topbar { padding: 7px 14px; }
.side { padding: 7px; }
.panel { padding: 0; }
.bottom { padding: 6px; }
.page { padding: 22px 24px 92px 24px; }
.card { background: rgba(255,255,255,.40); border: 1px solid rgba(255,255,255,.65); border-radius: 18px; padding: 16px;
        box-shadow: 0 6px 20px rgba(50,30,10,.10); }
.block { border-radius: 12px; padding: 8px 10px; background: rgba(255,255,255,.55); border-left: 3px solid #1668d6; }
.block.live { background: #ffffff; box-shadow: 0 0 0 2px #1f5fd6; }
.avatar { border-radius: 11px; background: rgba(255,255,255,.65); padding: 8px; color: #25365c; }
button { background: none; border: none; box-shadow: none; color: #25365c; border-radius: 20px; padding: 7px 13px; min-height: 20px; }
button:hover { background: rgba(255,255,255,.45); }
button.flat-nav { padding: 10px; }
button.flat-nav:checked, button.tab:checked { background: rgba(255,255,255,.88); color: #1b51b5; box-shadow: 0 3px 10px rgba(50,30,10,.16); }
button.solid { background: #1f5fd6; color: #fff; }
button.solid label { color: #fff; }
button.chip { background: rgba(255,255,255,.55); border: 1px solid rgba(255,255,255,.7); }
popover > contents { background: rgba(250,246,240,.97); color: #16233f; border-radius: 16px; padding: 12px; }
scale trough { background: rgba(22,35,63,.16); min-height: 5px; border-radius: 5px; }
scale highlight { background: #1f5fd6; border-radius: 5px; }
scale slider { background: #fff; min-width: 16px; min-height: 16px; border-radius: 16px; }
progressbar trough { background: rgba(22,35,63,.13); min-height: 6px; border-radius: 6px; border: none; }
progressbar progress { background: #1f5fd6; min-height: 6px; border-radius: 6px; border: none; }
progressbar trough, progressbar progress { min-width: 4px; }
progressbar.amber progress { background: #c76f00; }
progressbar.red progress { background: #c42323; }
picture.thumb { border-radius: 12px; }
";

struct Shell {
    store: Arc<Store>,
    window: gtk4::ApplicationWindow,
    backdrop: RefCell<Option<Backdrop>>,
    scroll: gtk4::ScrolledWindow,
    page: Cell<usize>,
    tabs: RefCell<Vec<(usize, gtk4::ToggleButton)>>,
    status: gtk4::Label,
    settings: RefCell<Value>,
    seen: RefCell<String>,
}

pub fn run(store: Arc<Store>) {
    let app = gtk4::Application::builder().application_id("com.uranio.Uranio").build();
    app.connect_activate(move |app| match app.active_window() {
        Some(window) => window.present(),
        None => build(app, store.clone()),
    });
    app.run_with_args::<&str>(&[]);
}

// ── piezas ─────────────────────────────────────────────────────

fn label(content: &str, class: &str) -> gtk4::Label {
    let label = gtk4::Label::builder().label(content).xalign(0.0).wrap(true).build();
    label.set_wrap_mode(gtk4::pango::WrapMode::WordChar);
    for name in class.split_whitespace() {
        label.add_css_class(name);
    }
    label
}

/// Texto de una sola línea que no se parte (píldoras, horas, botones).
fn tag(content: &str, class: &str) -> gtk4::Label {
    let label = label(content, class);
    label.set_wrap(false);
    label.set_valign(gtk4::Align::Center);
    label
}

fn row_box(spacing: i32) -> gtk4::Box {
    gtk4::Box::new(gtk4::Orientation::Horizontal, spacing)
}

fn column(spacing: i32) -> gtk4::Box {
    gtk4::Box::new(gtk4::Orientation::Vertical, spacing)
}

fn card(title: &str, note: &str) -> gtk4::Box {
    let card = column(10);
    card.add_css_class("card");
    let head = row_box(8);
    let name = label(title, "heading");
    name.set_hexpand(true);
    head.append(&name);
    head.append(&tag(note, "muted"));
    card.append(&head);
    card
}

fn colored(content: &str, color: &str) -> gtk4::Label {
    let label = tag("", "strong");
    label.set_markup(&format!("<span foreground=\"{color}\">{}</span>", glib::markup_escape_text(content)));
    label
}

fn color_index(name: &str) -> usize {
    name.chars().map(|c| c as usize).sum::<usize>() % PALETTE.len()
}

fn color_of(name: &str) -> &'static str {
    PALETTE[color_index(name)]
}

fn item(mark: &str, color: &str, title: &str, detail: &str, end: Option<gtk4::Label>) -> gtk4::Box {
    let line = row_box(12);
    let badge = colored(mark, color);
    badge.add_css_class("avatar");
    badge.set_width_chars(2);
    badge.set_xalign(0.5);
    line.append(&badge);
    let words = column(1);
    words.set_hexpand(true);
    words.set_valign(gtk4::Align::Center);
    words.append(&label(title, "strong"));
    if !detail.is_empty() {
        words.append(&label(detail, "muted"));
    }
    line.append(&words);
    if let Some(end) = end {
        line.append(&end);
    }
    line
}

fn empty(card: &gtk4::Box, is_empty: bool, message: &str) {
    if is_empty {
        card.append(&label(message, "muted"));
    }
}

fn initial(name: &str) -> String {
    name.chars().next().map(|c| c.to_uppercase().to_string()).unwrap_or_else(|| "·".into())
}

fn date_name(date: NaiveDate) -> String {
    let day = DAYS[date.weekday().num_days_from_monday() as usize];
    format!("{day} {} de {}", date.day(), MONTHS[date.month0() as usize])
}

fn when(moment: NaiveDateTime) -> String {
    format!("{} · {}", date_name(moment.date()), moment.format("%H:%M"))
}

fn minutes(time: &str) -> i64 {
    time.split_once(':')
        .and_then(|(h, m)| Some(h.parse::<i64>().ok()? * 60 + m.parse::<i64>().ok()?))
        .unwrap_or(0)
}

fn plural(count: i64, word: &str) -> String {
    format!("{count} {word}{}", if count == 1 { "" } else { "s" })
}

fn days_left(date: &str) -> Option<i64> {
    let date = NaiveDate::parse_from_str(date, "%Y-%m-%d").ok()?;
    Some((date - Local::now().date_naive()).num_days())
}

fn number(value: &Value, key: &str) -> Option<f64> {
    value.get(key).and_then(Value::as_f64)
}

fn pending(state: &Value) -> Vec<&Value> {
    let mut tasks: Vec<&Value> = list(state, "tasks").iter().filter(|t| !flag(t, "done")).collect();
    tasks.sort_by_key(|t| local_time(text(t, "due")).unwrap_or(NaiveDateTime::MAX));
    tasks
}

fn exams(state: &Value) -> Vec<&Value> {
    let mut exams: Vec<&Value> =
        list(state, "exams").iter().filter(|x| days_left(text(x, "date")).is_some_and(|d| d >= 0)).collect();
    exams.sort_by_key(|x| (text(x, "date").to_string(), text(x, "time").to_string()));
    exams
}

fn classes(state: &Value, weekday: u32) -> Vec<&Value> {
    let mut blocks: Vec<&Value> = list(state, "schedule")
        .iter()
        .filter(|b| b.get("day").and_then(Value::as_u64) == Some(u64::from(weekday)))
        .collect();
    blocks.sort_by_key(|b| minutes(text(b, "start")));
    blocks
}

fn block_name(block: &Value) -> &str {
    if flag(block, "isBreak") { "Receso" } else { text(block, "subject") }
}

fn task_item(task: &Value) -> gtk4::Box {
    let course = match text(task, "course") {
        "" => "Personal",
        name => name,
    };
    let due = local_time(text(task, "due"));
    let end = due.map(|due| {
        let left = due - Local::now().naive_local();
        if left < Duration::zero() {
            tag("Atrasada", "pill red")
        } else if left < Duration::days(1) {
            tag("Hoy", "pill red")
        } else {
            tag(&plural(left.num_days(), "día"), "pill")
        }
    });
    let detail = due.map_or_else(|| course.to_string(), |due| format!("{course} · {}", when(due)));
    item(&initial(course), color_of(course), text(task, "title"), &detail, end)
}

fn absence_item(absence: &Value) -> gtk4::Box {
    let count = number(absence, "count").unwrap_or(0.0);
    let limit = number(absence, "limit").unwrap_or(0.0);
    let used = if limit > 0.0 { count / limit } else { 0.0 };
    let line = column(5);
    let head = row_box(8);
    let name = label(text(absence, "subject"), "strong");
    name.set_hexpand(true);
    head.append(&name);
    head.append(&tag(&format!("{count} de {limit}"), "muted"));
    line.append(&head);
    let bar = gtk4::ProgressBar::new();
    bar.set_fraction(used.clamp(0.0, 1.0));
    if used >= 0.8 {
        bar.add_css_class("red");
    } else if used >= 0.5 {
        bar.add_css_class("amber");
    }
    line.append(&bar);
    line
}

fn open_uri(uri: &str) {
    let context = gio::AppLaunchContext::new();
    context.unsetenv("GSK_RENDERER"); // es solo para nuestra ventana
    let _ = gio::AppInfo::launch_default_for_uri(uri, Some(&context));
}

fn open_folder(path: &Path) {
    open_uri(&gio::File::for_path(path).uri());
}

// ── gráfica ────────────────────────────────────────────────────

/// Horas de clase (azul) y entregas o exámenes (gris) de los próximos 14 días.
fn workload(state: &Value) -> (Vec<f64>, Vec<f64>) {
    let today = Local::now().date_naive();
    let mut hours = Vec::new();
    let mut due = Vec::new();
    for offset in 0..14 {
        let day = today + Duration::days(offset);
        let key = day.format("%Y-%m-%d").to_string();
        let exam_count = list(state, "exams").iter().filter(|x| text(x, "date") == key).count();
        let class_minutes: i64 = classes(state, day.weekday().number_from_monday())
            .iter()
            .filter(|b| !flag(b, "isBreak"))
            .map(|b| minutes(text(b, "end")) - minutes(text(b, "start")))
            .sum();
        hours.push(if exam_count > 0 { 0.0 } else { class_minutes as f64 / 60.0 });
        let tasks = pending(state)
            .iter()
            .filter(|t| local_time(text(t, "due")).is_some_and(|d| d.date() == day))
            .count();
        due.push((tasks + exam_count) as f64);
    }
    (hours, due)
}

fn chart(hours: Vec<f64>, due: Vec<f64>) -> gtk4::DrawingArea {
    let area = gtk4::DrawingArea::builder().content_height(170).hexpand(true).build();
    area.set_draw_func(move |_, cr, width, height| {
        let (width, height) = (f64::from(width), f64::from(height) - 18.0);
        let top = hours.iter().chain(&due).fold(1.0_f64, |a, &b| a.max(b)) * 1.15;
        let point = |index: usize, value: f64| (index as f64 / 13.0 * width, height - value / top * height);
        cr.set_line_width(1.0);
        cr.set_source_rgba(0.09, 0.14, 0.25, 0.10);
        for step in 0..4 {
            let y = f64::from(step) * height / 3.0;
            cr.move_to(0.0, y);
            cr.line_to(width, y);
        }
        let _ = cr.stroke();
        let trace = |values: &[f64]| {
            for (index, &value) in values.iter().enumerate() {
                let (x, y) = point(index, value);
                if index == 0 {
                    cr.move_to(x, y);
                } else {
                    cr.line_to(x, y);
                }
            }
        };
        trace(&hours);
        cr.line_to(width, height);
        cr.line_to(0.0, height);
        cr.close_path();
        let fill = gtk4::cairo::LinearGradient::new(0.0, 0.0, 0.0, height);
        fill.add_color_stop_rgba(0.0, 0.12, 0.37, 0.84, 0.30);
        fill.add_color_stop_rgba(1.0, 0.12, 0.37, 0.84, 0.0);
        let _ = cr.set_source(&fill);
        let _ = cr.fill();
        cr.set_line_width(2.2);
        cr.set_source_rgb(0.12, 0.37, 0.84);
        trace(&hours);
        let _ = cr.stroke();
        cr.set_source_rgba(0.09, 0.14, 0.25, 0.45);
        trace(&due);
        let _ = cr.stroke();
        cr.set_font_size(10.0);
        let today = Local::now().date_naive();
        for index in [0usize, 3, 6, 9, 13] {
            let day = today + Duration::days(index as i64);
            let name = format!("{} {}", day.day(), &MONTHS[day.month0() as usize][..3]);
            let x = (index as f64 / 13.0 * width - 14.0).clamp(0.0, (width - 34.0).max(0.0));
            cr.move_to(x, height + 14.0);
            let _ = cr.show_text(&name);
        }
    });
    area
}

// ── páginas ────────────────────────────────────────────────────

fn home(state: &Value) -> gtk4::Widget {
    let now = Local::now().naive_local();
    let minute = i64::from(now.hour() * 60 + now.minute());
    let today = classes(state, now.weekday().number_from_monday());
    let exam_today = exams(state).into_iter().find(|x| days_left(text(x, "date")) == Some(0));
    let current = today.iter().find(|b| minutes(text(b, "start")) <= minute && minute < minutes(text(b, "end")));
    let next = today.iter().find(|b| !flag(b, "isBreak") && minutes(text(b, "start")) > minute);

    let grid = gtk4::Grid::builder().column_spacing(14).row_spacing(14).column_homogeneous(true).build();

    let live = card("Ahora", "");
    let (title, pill, under) = match (exam_today, current, next) {
        (Some(x), _, _) => (text(x, "subject"), "Hoy hay examen".to_string(), format!("A las {}", text(x, "time"))),
        (None, Some(b), _) => (
            block_name(b),
            format!("Quedan {} min", minutes(text(b, "end")) - minute),
            format!("Hasta las {} {}", text(b, "end"), text(b, "room")),
        ),
        (None, None, Some(b)) => (text(b, "subject"), "Siguiente".into(), format!("A las {} {}", text(b, "start"), text(b, "room"))),
        _ => ("Sin más clases", "Libre".into(), "Descansa un rato".into()),
    };
    live.append(&label(title, "big"));
    let pills = row_box(8);
    pills.append(&tag(&pill, "pill"));
    pills.append(&label(&under, "muted"));
    live.append(&pills);
    if let Some(b) = next.filter(|_| current.is_some()) {
        let foot = item("⏭", color_of(text(b, "subject")), text(b, "subject"), &format!("Sigue a las {}", text(b, "start")), None);
        foot.set_vexpand(true);
        foot.set_valign(gtk4::Align::End);
        live.append(&foot);
    }
    grid.attach(&live, 0, 0, 2, 1);

    let (hours, due) = workload(state);
    let flow = card("Próximas dos semanas", "14 días");
    let legend = row_box(36);
    for (name, value) in [("● Horas de clase", format!("{:.1}", hours.iter().sum::<f64>())),
                          ("● Entregas y exámenes", format!("{}", due.iter().sum::<f64>()))] {
        let part = column(0);
        part.append(&label(name, "muted"));
        part.append(&label(&value, "number"));
        legend.append(&part);
    }
    flow.append(&legend);
    flow.append(&chart(hours, due));
    grid.attach(&flow, 2, 0, 3, 1);

    let tasks = pending(state);
    let recent = card("Próximas entregas", &format!("{} pendientes", tasks.len()));
    for task in tasks.iter().take(5) {
        recent.append(&task_item(task));
    }
    empty(&recent, tasks.is_empty(), "Nada pendiente. Disfruta el respiro.");
    grid.attach(&recent, 0, 1, 3, 1);

    let goals = card("Asistencia", "faltas");
    let mut absences: Vec<&Value> = list(state, "absences").iter().collect();
    absences.sort_by(|a, b| number(b, "count").unwrap_or(0.0).total_cmp(&number(a, "count").unwrap_or(0.0)));
    for absence in absences.iter().take(4) {
        goals.append(&absence_item(absence));
    }
    empty(&goals, absences.is_empty(), "Aparece al cargar tu horario en el iPhone.");
    grid.attach(&goals, 3, 1, 2, 1);

    let links = row_box(8);
    for (name, uri) in [("WhatsApp", "https://web.whatsapp.com"), ("Instagram", "https://www.instagram.com"),
                        ("Classroom", "https://classroom.google.com"), ("iCloud", "https://www.icloud.com")] {
        let button = gtk4::Button::with_label(&format!("{name} ↗"));
        button.add_css_class("chip");
        button.connect_clicked(move |_| open_uri(uri));
        links.append(&button);
    }
    grid.attach(&links, 0, 2, 5, 1);
    grid.upcast()
}

fn tasks_page(state: &Value) -> gtk4::Widget {
    let all = pending(state);
    let limit = Local::now().naive_local() + Duration::days(7);
    let soon = |t: &&Value| local_time(text(t, "due")).is_some_and(|d| d < limit);
    let page = column(14);
    let week = card("Esta semana", "");
    for task in all.iter().filter(|t| soon(t)) {
        week.append(&task_item(task));
    }
    empty(&week, !all.iter().any(soon), "Semana libre.");
    let later = card("Después", "");
    for task in all.iter().filter(|t| !soon(t)) {
        later.append(&task_item(task));
    }
    empty(&later, all.iter().all(soon), "Nada más.");
    let done = card("Entregadas", "");
    let finished: Vec<&Value> = list(state, "tasks").iter().filter(|t| flag(t, "done")).collect();
    for task in finished.iter().rev().take(12) {
        done.append(&item("✓", "#1f8f4e", text(task, "title"), text(task, "course"), None));
    }
    empty(&done, finished.is_empty(), "Aún ninguna.");
    for part in [week, later, done] {
        page.append(&part);
    }
    page.upcast()
}

fn school_page(state: &Value) -> gtk4::Widget {
    let now = Local::now().naive_local();
    let minute = i64::from(now.hour() * 60 + now.minute());
    let page = column(14);

    let week = card("Horario", "tu semana");
    let days = row_box(8);
    days.set_homogeneous(true);
    for day in 1..=5u32 {
        let today = now.weekday().number_from_monday() == day;
        let list_day = column(6);
        list_day.append(&label(DAYS[day as usize - 1], if today { "strong" } else { "muted" }));
        for block in classes(state, day) {
            let cell = column(1);
            cell.add_css_class("block");
            if !flag(block, "isBreak") {
                cell.add_css_class(&format!("c{}", color_index(text(block, "subject"))));
            }
            if today && minutes(text(block, "start")) <= minute && minute < minutes(text(block, "end")) {
                cell.add_css_class("live");
            }
            cell.append(&colored(&format!("{} – {}", text(block, "start"), text(block, "end")),
                                 if flag(block, "isBreak") { "#6b6b78" } else { color_of(text(block, "subject")) }));
            cell.append(&label(block_name(block), "strong"));
            if !text(block, "room").is_empty() {
                cell.append(&label(text(block, "room"), "muted"));
            }
            list_day.append(&cell);
        }
        days.append(&list_day);
    }
    week.append(&days);
    empty(&week, list(state, "schedule").is_empty(), "Pégalo en el iPhone: Escuela › Horario.");
    page.append(&week);

    let grid = gtk4::Grid::builder().column_spacing(14).row_spacing(14).column_homogeneous(true).build();
    let grades = card("Calificaciones", "promedio");
    for course in list(state, "grades") {
        let average = number(course, "average");
        let line = column(5);
        line.append(&item(&initial(text(course, "subject")), color_of(text(course, "subject")), text(course, "subject"),
                          text(course, "outlook"),
                          Some(tag(&average.map_or("—".into(), |a| format!("{a:.1}")), "number"))));
        let bar = gtk4::ProgressBar::new();
        bar.set_fraction((average.unwrap_or(0.0) / 100.0).clamp(0.0, 1.0));
        line.append(&bar);
        grades.append(&line);
    }
    empty(&grades, list(state, "grades").is_empty(), "Agrega rubros en el iPhone.");
    grid.attach(&grades, 0, 0, 1, 2);

    let next = card("Exámenes", "próximos");
    for exam in exams(state) {
        let left = days_left(text(exam, "date")).unwrap_or(0);
        let date = NaiveDate::parse_from_str(text(exam, "date"), "%Y-%m-%d").map(date_name).unwrap_or_default();
        next.append(&item(&left.to_string(), "#c76f00", text(exam, "subject"),
                          &format!("{date} · {}", text(exam, "time")),
                          Some(tag(match left { 0 => "Hoy", 1 => "día", _ => "días" }, "pill"))));
    }
    empty(&next, exams(state).is_empty(), "Todo tranquilo.");
    grid.attach(&next, 1, 0, 1, 1);

    let absences = card("Asistencia", "faltas");
    for absence in list(state, "absences") {
        absences.append(&absence_item(absence));
    }
    empty(&absences, list(state, "absences").is_empty(), "Sin materias todavía.");
    grid.attach(&absences, 1, 1, 1, 1);
    page.append(&grid);
    page.upcast()
}

fn agenda_page(state: &Value) -> gtk4::Widget {
    let page = column(14);
    let reminders = card("Recordatorios", "");
    for reminder in list(state, "reminders") {
        let due = local_time(text(reminder, "due")).map(|d| format!(" · {}", date_name(d.date()))).unwrap_or_default();
        reminders.append(&item("○", color_of(text(reminder, "list")), text(reminder, "title"),
                               &format!("{}{due}", text(reminder, "list")), None));
    }
    empty(&reminders, list(state, "reminders").is_empty(), "Sin recordatorios.");
    page.append(&reminders);

    let now = Local::now().naive_local();
    let mut events: Vec<(NaiveDateTime, &Value)> = list(state, "events")
        .iter()
        .filter(|e| local_time(text(e, "end")).is_some_and(|end| end >= now))
        .filter_map(|e| Some((local_time(text(e, "start"))?, e)))
        .collect();
    events.sort_by_key(|e| e.0);
    let mut day: Option<(NaiveDate, gtk4::Box)> = None;
    for (start, event) in &events {
        if day.as_ref().is_none_or(|(date, _)| *date != start.date()) {
            let section = card(&date_name(start.date()), "");
            page.append(&section);
            day = Some((start.date(), section));
        }
        let detail = if flag(event, "allDay") {
            "Todo el día".to_string()
        } else {
            let end = local_time(text(event, "end")).map(|d| d.format(" – %H:%M").to_string()).unwrap_or_default();
            format!("{}{end}", start.format("%H:%M"))
        };
        if let Some((_, section)) = &day {
            section.append(&item("•", color_of(text(event, "calendar")), text(event, "title"), &detail, None));
        }
    }
    if events.is_empty() {
        let none = card("Calendario", "");
        none.append(&label("Sin eventos. Da permiso de calendario en el iPhone.", "muted"));
        page.append(&none);
    }
    page.upcast()
}

fn size_text(bytes: u64) -> String {
    if bytes < 1 << 20 {
        format!("{} KB", bytes.div_ceil(1024))
    } else {
        format!("{:.1} MB", bytes as f64 / f64::from(1 << 20))
    }
}

/// Copia a la carpeta de salida en segundo plano: el iPhone la recoge desde ahí.
fn send(store: &Arc<Store>, files: Vec<PathBuf>) {
    let store = store.clone();
    thread::spawn(move || {
        for path in files {
            let opened = std::fs::File::open(&path).and_then(|f| Ok((f.metadata()?.len(), f)));
            let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
            if let Ok((length, mut file)) = opened {
                if let Err(error) = store.save("para-iphone", &name, &mut file, length) {
                    eprintln!("no se pudo copiar {name}: {error}");
                }
            }
        }
    });
}

fn files_page(shell: &Shell) -> gtk4::Widget {
    let page = column(14);
    let store = &shell.store;

    let drop = card("Enviar al iPhone", "arrastra aquí");
    drop.append(&label("Suelta archivos en esta tarjeta o elígelos. En el iPhone: Compartir › Archivos.", "muted"));
    let choose = gtk4::Button::with_label("Elegir archivos");
    choose.add_css_class("solid");
    choose.set_halign(gtk4::Align::Start);
    let (window, shared) = (shell.window.clone(), store.clone());
    choose.connect_clicked(move |_| {
        let shared = shared.clone();
        gtk4::FileDialog::builder().title("Enviar al iPhone").build().open_multiple(
            Some(&window),
            gio::Cancellable::NONE,
            move |result| {
                if let Ok(files) = result {
                    let paths = (0..files.n_items())
                        .filter_map(|i| files.item(i).and_downcast::<gio::File>()?.path())
                        .collect();
                    send(&shared, paths);
                }
            },
        );
    });
    drop.append(&choose);
    let target = gtk4::DropTarget::new(gdk::FileList::static_type(), gdk::DragAction::COPY);
    let shared = store.clone();
    target.connect_drop(move |_, value, _, _| {
        let Ok(files) = value.get::<gdk::FileList>() else { return false };
        send(&shared, files.files().iter().filter_map(|f| f.path()).collect());
        true
    });
    drop.add_controller(target);
    for file in store.listing("para-iphone").iter().take(10) {
        drop.append(&item("↑", "#1668d6", &file.name, &size_text(file.size), None));
    }
    page.append(&drop);

    let photos = store.listing("fotos");
    let gallery = card("Fotos del iPhone", &format!("{}", photos.len()));
    let flow = gtk4::FlowBox::builder().selection_mode(gtk4::SelectionMode::None)
        .max_children_per_line(8).min_children_per_line(3).column_spacing(8).row_spacing(8).homogeneous(true).build();
    for photo in photos.iter().take(32) {
        let Ok(small) = gtk4::gdk_pixbuf::Pixbuf::from_file_at_scale(&photo.path, 240, 240, true) else { continue };
        let format = if small.has_alpha() { gdk::MemoryFormat::R8g8b8a8 } else { gdk::MemoryFormat::R8g8b8 };
        let texture = gdk::MemoryTexture::new(small.width(), small.height(), format, &small.read_pixel_bytes(),
                                              small.rowstride() as usize);
        let picture = gtk4::Picture::for_paintable(&texture);
        picture.set_content_fit(gtk4::ContentFit::Cover);
        picture.set_overflow(gtk4::Overflow::Hidden);
        picture.add_css_class("thumb");
        picture.set_size_request(96, 96);
        let button = gtk4::Button::builder().child(&picture).build();
        let path = photo.path.clone();
        button.connect_clicked(move |_| open_folder(&path));
        flow.insert(&button, -1);
    }
    gallery.append(&flow);
    empty(&gallery, photos.is_empty(), "En el iPhone: Compartir › Fotos.");
    let folder = gtk4::Button::with_label("Abrir carpeta");
    folder.add_css_class("chip");
    folder.set_halign(gtk4::Align::Start);
    let path = store.root.join("fotos");
    folder.connect_clicked(move |_| open_folder(&path));
    gallery.append(&folder);
    page.append(&gallery);

    let received = store.listing("archivos");
    let files = card("Archivos del iPhone", &format!("{}", received.len()));
    for file in received.iter().take(20) {
        files.append(&item("↓", "#1f8f4e", &file.name, &size_text(file.size), None));
    }
    empty(&files, received.is_empty(), "Nada todavía.");
    // Solo se abre la carpeta: abrir un archivo recibido podría ejecutarlo.
    let folder = gtk4::Button::with_label("Abrir carpeta");
    folder.add_css_class("chip");
    folder.set_halign(gtk4::Align::Start);
    let path = store.root.join("archivos");
    folder.connect_clicked(move |_| open_folder(&path));
    files.append(&folder);
    page.append(&files);
    page.upcast()
}

fn qr_texture(data: &str) -> Option<gdk::MemoryTexture> {
    let code = qrcode::QrCode::new(data).ok()?;
    let (modules, colors) = (code.width(), code.to_colors());
    let (scale, quiet) = (6, 2);
    let side = (modules + quiet * 2) * scale;
    let mut pixels = vec![255u8; side * side * 3];
    for (index, color) in colors.iter().enumerate() {
        if *color != qrcode::Color::Dark {
            continue;
        }
        let (x, y) = ((index % modules + quiet) * scale, (index / modules + quiet) * scale);
        for row in y..y + scale {
            pixels[(row * side + x) * 3..(row * side + x + scale) * 3].fill(0);
        }
    }
    Some(gdk::MemoryTexture::new(side as i32, side as i32, gdk::MemoryFormat::R8g8b8,
                                 &glib::Bytes::from_owned(pixels), side * 3))
}

fn pair_page(shell: &Shell) -> gtk4::Widget {
    let grid = gtk4::Grid::builder().column_spacing(14).row_spacing(14).build();
    let address = format!("{}:{PORT}", store::lan_address());
    let code = &shell.store.code;

    let qr = card("Escanea desde el iPhone", "");
    if let Some(texture) = qr_texture(&format!("uranio://pair?host={address}&code={code}")) {
        let picture = gtk4::Picture::for_paintable(&texture);
        picture.set_size_request(240, 240);
        picture.set_halign(gtk4::Align::Center);
        qr.append(&picture);
    }
    qr.append(&label("Contiene tu código: no lo compartas.", "muted"));
    grid.attach(&qr, 0, 0, 1, 1);

    let how = card("Cómo", "misma red Wi-Fi");
    how.set_hexpand(true);
    for (step, words) in [("1", "Abre Uranio en el iPhone."),
                          ("2", "Toca «Vincular tu PC» y luego «Escanear QR»."),
                          ("3", "Listo: se sincroniza cada vez que la abres.")] {
        how.append(&item(step, "#1668d6", words, "", None));
    }
    for (name, value) in [("A mano · dirección", address.as_str()), ("Código", code.as_str())] {
        how.append(&label(name, "muted"));
        let value = label(value, "number");
        value.set_selectable(true);
        how.append(&value);
    }
    grid.attach(&how, 1, 0, 1, 1);
    grid.upcast()
}

// ── ventana ────────────────────────────────────────────────────

/// El fondo elegido o, si no, el del escritorio.
fn wallpaper(settings: &Value) -> Option<PathBuf> {
    let existing = |path: &str| Some(PathBuf::from(path.trim().trim_start_matches("file://"))).filter(|p| p.is_file());
    if let Some(path) = existing(text(settings, "fondo")) {
        return Some(path);
    }
    let config = store::home().join(".config/illogical-impulse/config.json");
    let shell: Option<Value> = std::fs::read(config).ok().and_then(|b| serde_json::from_slice(&b).ok());
    if let Some(path) = shell.as_ref().and_then(|v| v["background"]["wallpaperPath"].as_str()).and_then(existing) {
        return Some(path);
    }
    let output = Command::new("gsettings").args(["get", "org.gnome.desktop.background", "picture-uri"]).output().ok()?;
    existing(String::from_utf8_lossy(&output.stdout).trim().trim_matches('\''))
}

fn settings_file() -> PathBuf {
    glib::user_config_dir().join("uranio/ajustes.json")
}

impl Shell {
    fn look(&self) {
        let settings = self.settings.borrow();
        let tint = number(&settings, "cristal").unwrap_or(0.50) as f32;
        let blur = number(&settings, "desenfoque").unwrap_or(9.0) as usize;
        if let Some(backdrop) = self.backdrop.borrow().as_ref() {
            backdrop.set_look(wallpaper(&settings).as_deref(), tint, blur.clamp(1, 24));
        }
    }

    fn change(&self, key: &str, value: Value) {
        self.settings.borrow_mut()[key] = value;
        let file = settings_file();
        if let Some(folder) = file.parent() {
            let _ = std::fs::create_dir_all(folder);
        }
        let _ = std::fs::write(file, self.settings.borrow().to_string());
        self.look();
    }

    /// Algo que, al cambiar, obliga a redibujar la página.
    fn key(&self) -> String {
        let now = Local::now();
        // Solo Inicio y Escuela cambian con el reloj.
        let clock = if matches!(self.page.get(), 0 | 2) { now.minute() } else { now.hour() };
        format!("{}|{clock}|{}|{:?}", self.page.get(), now.date_naive(), self.store.stamp())
    }

    fn render(&self) {
        *self.seen.borrow_mut() = self.key();
        let state = self.store.state();
        let index = self.page.get();
        let page = column(14);
        page.add_css_class("page");
        let head = row_box(10);
        let words = column(0);
        words.set_hexpand(true);
        words.append(&label(if index == 0 { "Bienvenido de vuelta" } else { "Uranio" }, "over"));
        words.append(&label(if index == 0 { "Resumen" } else { PAGES[index].0 }, "title"));
        head.append(&words);
        head.append(&tag(&date_name(Local::now().date_naive()), "muted"));
        page.append(&head);
        page.append(&match index {
            0 => home(&state),
            1 => tasks_page(&state),
            2 => school_page(&state),
            3 => agenda_page(&state),
            4 => files_page(self),
            _ => pair_page(self),
        });
        let position = self.scroll.vadjustment().value();
        self.scroll.set_child(Some(&page));
        let adjustment = self.scroll.vadjustment();
        glib::idle_add_local_once(move || adjustment.set_value(position));

        let synced = state.get("syncedAt").and_then(Value::as_i64)
            .and_then(|t| DateTime::from_timestamp(t, 0))
            .map(|t| t.with_timezone(&Local).format("iPhone sincronizado %d/%m %H:%M").to_string());
        self.status.set_label(synced.as_deref().unwrap_or("Aún sin iPhone"));
    }

    fn go(&self, index: usize) {
        let moved = self.page.replace(index) != index;
        for (page, button) in self.tabs.borrow().iter() {
            button.set_active(*page == index);
        }
        if moved {
            self.scroll.vadjustment().set_value(0.0);
            self.render();
        }
    }
}

fn slider(shell: &Rc<Shell>, name: &str, key: &'static str, range: (f64, f64), value: f64) -> gtk4::Box {
    let part = column(2);
    part.append(&label(name, "muted"));
    let scale = gtk4::Scale::with_range(gtk4::Orientation::Horizontal, range.0, range.1, (range.1 - range.0) / 40.0);
    scale.set_value(value);
    scale.set_size_request(220, -1);
    let shell = Rc::downgrade(shell);
    scale.connect_value_changed(move |scale| {
        if let Some(shell) = shell.upgrade() {
            shell.change(key, json!(scale.value()));
        }
    });
    part.append(&scale);
    part
}

fn build(app: &gtk4::Application, store: Arc<Store>) {
    let display = gdk::Display::default().expect("sin pantalla");
    if let Some(settings) = gtk4::Settings::default() {
        // El diseño es claro y propio: el tema del sistema no debe mezclarse.
        settings.set_gtk_theme_name(Some("Default"));
        settings.set_gtk_application_prefer_dark_theme(false);
    }
    let css = gtk4::CssProvider::new();
    let subjects: String =
        PALETTE.iter().enumerate().map(|(i, c)| format!(".block.c{i} {{ border-left-color: {c}; }}\n")).collect();
    css.load_from_string(&format!("{CSS}{subjects}"));
    gtk4::style_context_add_provider_for_display(&display, &css, gtk4::STYLE_PROVIDER_PRIORITY_USER + 1);

    let window = gtk4::ApplicationWindow::builder()
        .application(app)
        .title("Uranio")
        .default_width(1180)
        .default_height(800)
        .build();
    let scroll = gtk4::ScrolledWindow::builder().hscrollbar_policy(gtk4::PolicyType::Never).build();
    scroll.set_overflow(gtk4::Overflow::Hidden);
    let settings: Value = std::fs::read(settings_file())
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
        .filter(Value::is_object)
        .unwrap_or_else(|| json!({}));
    let shell = Rc::new(Shell {
        store,
        window: window.clone(),
        backdrop: RefCell::new(None),
        scroll: scroll.clone(),
        page: Cell::new(0),
        tabs: RefCell::new(Vec::new()),
        status: tag("", "muted"),
        settings: RefCell::new(settings),
        seen: RefCell::new(String::new()),
    });

    // Barra de arriba.
    let top = row_box(10);
    top.add_css_class("topbar");
    top.append(&tag("U", "logo"));
    top.append(&tag("Uranio", "strong"));
    let space = tag("Tu escuela", "muted");
    space.set_hexpand(true);
    top.append(&space);
    top.append(&shell.status);

    let adjust = column(10);
    let (tint, blur) = {
        let settings = shell.settings.borrow();
        (number(&settings, "cristal").unwrap_or(0.50), number(&settings, "desenfoque").unwrap_or(9.0))
    };
    adjust.append(&slider(&shell, "Blanco del cristal", "cristal", (0.15, 0.85), tint));
    adjust.append(&slider(&shell, "Desenfoque", "desenfoque", (1.0, 24.0), blur));
    let picture = gtk4::Button::with_label("Elegir otro fondo");
    picture.add_css_class("chip");
    let weak = Rc::downgrade(&shell);
    picture.connect_clicked(move |_| {
        let Some(shell) = weak.upgrade() else { return };
        let images = gtk4::FileFilter::new();
        images.add_pixbuf_formats();
        images.set_name(Some("Imágenes"));
        let dialog = gtk4::FileDialog::builder().title("Fondo de Uranio").default_filter(&images).build();
        let weak = weak.clone();
        dialog.open(Some(&shell.window), gio::Cancellable::NONE, move |result| {
            if let (Some(shell), Some(path)) = (weak.upgrade(), result.ok().and_then(|f| f.path())) {
                shell.change("fondo", json!(path.to_string_lossy()));
            }
        });
    });
    adjust.append(&picture);
    let desktop = gtk4::Button::with_label("Usar el del escritorio");
    desktop.add_css_class("chip");
    let weak = Rc::downgrade(&shell);
    desktop.connect_clicked(move |_| {
        if let Some(shell) = weak.upgrade() {
            shell.change("fondo", json!(""));
        }
    });
    adjust.append(&desktop);
    let popover = gtk4::Popover::builder().child(&adjust).build();
    let menu = gtk4::MenuButton::builder().label("Ajustar cristal").popover(&popover).build();
    top.append(&menu);
    let close = gtk4::Button::from_icon_name("window-close-symbolic");
    let target = window.clone();
    close.connect_clicked(move |_| target.close());
    top.append(&close);
    let top = gtk4::WindowHandle::builder().child(&top).build();

    // Barra lateral (iconos) y pestañas (texto): las dos llevan a las mismas páginas.
    let side = column(4);
    side.add_css_class("side");
    let bottom = row_box(4);
    bottom.add_css_class("bottom");
    for (index, (name, icon)) in PAGES.iter().enumerate() {
        let round = gtk4::ToggleButton::builder().icon_name(*icon).tooltip_text(*name).build();
        round.add_css_class("flat-nav");
        side.append(&round);
        let pill = gtk4::ToggleButton::with_label(name);
        pill.add_css_class("tab");
        bottom.append(&pill);
        for button in [round, pill] {
            button.set_active(index == 0);
            let weak = Rc::downgrade(&shell);
            button.connect_clicked(move |_| {
                if let Some(shell) = weak.upgrade() {
                    shell.go(index);
                }
            });
            shell.tabs.borrow_mut().push((index, button));
        }
    }

    let backdrop = Backdrop::new(&top, &side, &scroll, &bottom);
    window.set_child(Some(&backdrop));
    window.set_titlebar(Some(&gtk4::Box::new(gtk4::Orientation::Horizontal, 0)));
    shell.backdrop.replace(Some(backdrop));
    shell.look();
    shell.render();
    window.present();

    // Lo que llegue del iPhone aparece solo.
    let timer = shell.clone();
    glib::timeout_add_seconds_local(3, move || {
        if !timer.window.is_visible() {
            return glib::ControlFlow::Break;
        }
        if *timer.seen.borrow() != timer.key() {
            timer.render();
        }
        glib::ControlFlow::Continue
    });
}

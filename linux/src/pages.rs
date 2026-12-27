//! El contenido de cada página. Cada `card` es un panel de cristal.

use std::cell::{Cell, RefCell};
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::sync::Arc;
use std::thread;

use chrono::{Datelike, Duration, Local, NaiveDate, NaiveDateTime, Timelike};
use gtk4::prelude::*;
use gtk4::{gdk, gio, glib};
use serde_json::Value;

use crate::draw::{self, Day, Slot, Stage};
use crate::server::PORT;
use crate::store::{self, flag, list, local_time, text, Store};

const DAYS: [&str; 7] = ["lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"];
const MONTHS: [&str; 12] = ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto",
                            "septiembre", "octubre", "noviembre", "diciembre"];
/// Los mismos colores por materia que en el iPhone.
pub const PALETTE: [&str; 8] = ["#4aa3ff", "#c77dff", "#ff5c85", "#ffb340", "#4ade80", "#4fd1e8", "#8b87ff", "#ffd93d"];

/// Lo que una página necesita de la ventana.
pub struct Context {
    pub store: Arc<Store>,
    pub window: gtk4::ApplicationWindow,
    pub stage: Stage,
    pub go: Rc<dyn Fn(usize)>,
    pub filter: Rc<Cell<usize>>,
    pub query: Rc<RefCell<String>>,
}

// ── piezas ─────────────────────────────────────────────────────

pub fn label(content: &str, class: &str) -> gtk4::Label {
    let label = gtk4::Label::builder().label(content).xalign(0.0).wrap(true).build();
    label.set_wrap_mode(gtk4::pango::WrapMode::WordChar);
    for name in class.split_whitespace() {
        label.add_css_class(name);
    }
    label
}

pub fn tag(content: &str, class: &str) -> gtk4::Label {
    let label = label(content, class);
    label.set_wrap(false);
    label.set_valign(gtk4::Align::Center);
    label
}

pub fn row_box(spacing: i32) -> gtk4::Box {
    gtk4::Box::new(gtk4::Orientation::Horizontal, spacing)
}

pub fn column(spacing: i32) -> gtk4::Box {
    gtk4::Box::new(gtk4::Orientation::Vertical, spacing)
}

fn card(title: &str, note: &str) -> gtk4::Box {
    let card = column(12);
    card.add_css_class("card");
    if !title.is_empty() {
        let head = row_box(8);
        let name = label(title, "heading");
        name.set_hexpand(true);
        head.append(&name);
        head.append(&tag(note, "muted"));
        card.append(&head);
    }
    card
}

fn colored(content: &str, color: &str, class: &str) -> gtk4::Label {
    let label = tag("", class);
    label.set_markup(&format!("<span foreground=\"{color}\">{}</span>", glib::markup_escape_text(content)));
    label
}

pub fn color_index(name: &str) -> usize {
    name.chars().map(|c| c as usize).sum::<usize>() % PALETTE.len()
}

fn color_of(name: &str) -> &'static str {
    PALETTE[color_index(name)]
}

fn item(mark: &str, color: &str, title: &str, detail: &str, end: Option<gtk4::Label>) -> gtk4::Box {
    let line = row_box(12);
    line.add_css_class("item");
    let badge = colored(mark, color, "avatar");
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

fn chip(title: &str, class: &str, action: impl Fn() + 'static) -> gtk4::Button {
    let button = gtk4::Button::with_label(title);
    button.add_css_class(class);
    button.set_halign(gtk4::Align::Start);
    button.connect_clicked(move |_| action());
    button
}

fn grid() -> gtk4::Grid {
    gtk4::Grid::builder().column_spacing(16).row_spacing(16).column_homogeneous(true).build()
}

fn initial(name: &str) -> String {
    name.chars().next().map(|c| c.to_uppercase().to_string()).unwrap_or_else(|| "·".into())
}

pub fn date_name(date: NaiveDate) -> String {
    let day = DAYS[date.weekday().num_days_from_monday() as usize];
    format!("{day} {} de {}", date.day(), MONTHS[date.month0() as usize])
}

fn minutes(time: &str) -> i64 {
    time.split_once(':')
        .and_then(|(h, m)| Some(h.parse::<i64>().ok()? * 60 + m.parse::<i64>().ok()?))
        .unwrap_or(0)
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

fn open_uri(uri: &str) {
    let context = gio::AppLaunchContext::new();
    context.unsetenv("GSK_RENDERER"); // es solo para nuestra ventana
    let _ = gio::AppInfo::launch_default_for_uri(uri, Some(&context));
}

fn open_path(path: &Path) {
    open_uri(&gio::File::for_path(path).uri());
}

fn task_item(task: &Value) -> gtk4::Widget {
    let course = match text(task, "course") {
        "" => "Personal",
        name => name,
    };
    let due = local_time(text(task, "due"));
    let done = flag(task, "done");
    let end = due.filter(|_| !done).map(|due| {
        let left = due - Local::now().naive_local();
        if left < Duration::zero() {
            tag("Atrasada", "pill red")
        } else if left < Duration::days(1) {
            tag(&format!("{} h", left.num_hours().max(1)), "pill amber")
        } else {
            let days = left.num_days();
            tag(&format!("{days} día{}", if days == 1 { "" } else { "s" }), "pill")
        }
    });
    let detail = due.map_or_else(
        || course.to_string(),
        |due| format!("{course} · {} · {}", date_name(due.date()), due.format("%H:%M")),
    );
    let (mark, color) = if done { ("✓".to_string(), "#4ade80") } else { (initial(course), color_of(course)) };
    let line = item(&mark, color, text(task, "title"), &detail, end);
    let link = text(task, "link").to_string();
    if !link.starts_with("https://") {
        return line.upcast();
    }
    let button = gtk4::Button::builder().child(&line).tooltip_text("Abrir en Classroom").build();
    button.add_css_class("plain");
    button.connect_clicked(move |_| open_uri(&link));
    button.upcast()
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
    bar.add_css_class(if used >= 0.8 { "red" } else if used >= 0.5 { "amber" } else { "green" });
    line.append(&bar);
    line
}

// ── Inicio ─────────────────────────────────────────────────────

fn hero(context: &Context, state: &Value) -> gtk4::Box {
    let now = Local::now().naive_local();
    let minute = i64::from(now.hour() * 60 + now.minute());
    let today = classes(state, now.weekday().number_from_monday());
    let exam = exams(state).into_iter().find(|x| days_left(text(x, "date")) == Some(0));
    let current = today.iter().find(|b| minutes(text(b, "start")) <= minute && minute < minutes(text(b, "end")));
    let next = today.iter().find(|b| !flag(b, "isBreak") && minutes(text(b, "start")) > minute);

    let (fraction, color, big, small, over, title, under) = if let Some(x) = exam {
        (1.0, "#ffb340", "!".to_string(), "examen".to_string(), "HOY HAY EXAMEN", text(x, "subject").to_string(),
         format!("A las {}", text(x, "time")))
    } else if let Some(b) = current {
        let (start, end) = (minutes(text(b, "start")), minutes(text(b, "end")));
        let after = next.map_or_else(|| format!("Hasta las {}", text(b, "end")),
                                     |n| format!("Sigue {} a las {}", text(n, "subject"), text(n, "start")));
        ((minute - start) as f64 / (end - start).max(1) as f64, color_of(block_name(b)),
         (end - minute).to_string(), "minutos".into(), "AHORA", block_name(b).to_string(), after)
    } else if let Some(b) = next {
        let wait = minutes(text(b, "start")) - minute;
        let big = if wait < 100 { wait.to_string() } else { format!("{}h", wait / 60) };
        (0.0, color_of(text(b, "subject")), big, if wait < 100 { "en min".into() } else { "faltan".into() },
         "SIGUIENTE CLASE", text(b, "subject").to_string(), format!("A las {} {}", text(b, "start"), text(b, "room")))
    } else {
        (1.0, "#4ade80", "✓".into(), "libre".into(), "HOY", "Sin más clases".into(), "Buen momento para adelantar tareas".into())
    };

    let card = card("", "");
    let line = row_box(22);
    line.append(&draw::ring(&context.stage, 150, fraction, color, big, small));
    let words = column(4);
    words.set_valign(gtk4::Align::Center);
    words.set_hexpand(true);
    words.append(&colored(over, color, "over"));
    words.append(&label(&title, "hero"));
    words.append(&label(&under, "muted"));
    if let Some(b) = current.filter(|b| !text(b, "room").is_empty()) {
        let room = tag(text(b, "room"), "pill");
        room.set_halign(gtk4::Align::Start);
        words.append(&room);
    }
    line.append(&words);
    card.append(&line);
    card
}

fn stat(context: &Context, value: &str, caption: &str, color: &str, page: usize) -> gtk4::Button {
    let inner = column(2);
    inner.add_css_class("card");
    inner.append(&colored(value, color, "number"));
    inner.append(&label(caption, "muted"));
    let button = gtk4::Button::builder().child(&inner).build();
    button.add_css_class("tile");
    let go = context.go.clone();
    button.connect_clicked(move |_| go(page));
    button
}

fn workload(state: &Value) -> Vec<Day> {
    let today = Local::now().date_naive();
    (0..14)
        .map(|offset| {
            let day = today + Duration::days(offset);
            let key = day.format("%Y-%m-%d").to_string();
            let mut due: Vec<String> = list(state, "exams")
                .iter()
                .filter(|x| text(x, "date") == key)
                .map(|x| format!("Examen: {}", text(x, "subject")))
                .collect();
            let class_minutes: i64 = if due.is_empty() {
                classes(state, day.weekday().number_from_monday())
                    .iter()
                    .filter(|b| !flag(b, "isBreak"))
                    .map(|b| minutes(text(b, "end")) - minutes(text(b, "start")))
                    .sum()
            } else {
                0
            };
            due.extend(
                pending(state)
                    .iter()
                    .filter(|t| local_time(text(t, "due")).is_some_and(|d| d.date() == day))
                    .map(|t| text(t, "title").to_string()),
            );
            Day {
                short: format!("{} {}", date_name(day).chars().take(3).collect::<String>(), day.day()),
                long: date_name(day),
                hours: class_minutes as f64 / 60.0,
                due,
            }
        })
        .collect()
}

pub fn home(context: &Context, state: &Value) -> gtk4::Widget {
    let page = grid();
    page.attach(&hero(context, state), 0, 0, 7, 2);

    let tasks = pending(state);
    let next_exam = exams(state).into_iter().next();
    let grades: Vec<f64> = list(state, "grades").iter().filter_map(|g| number(g, "average")).collect();
    let average = if grades.is_empty() { "—".to_string() } else {
        format!("{:.1}", grades.iter().sum::<f64>() / grades.len() as f64)
    };
    let missed: f64 = list(state, "absences").iter().filter_map(|a| number(a, "count")).sum();
    let exam_days = next_exam.and_then(|x| days_left(text(x, "date"))).map_or("—".to_string(), |d| d.to_string());
    let exam_name = next_exam.map_or("sin exámenes".to_string(), |x| format!("días para {}", text(x, "subject")));
    page.attach(&stat(context, &tasks.len().to_string(), "entregas pendientes", "#4aa3ff", 1), 7, 0, 3, 1);
    page.attach(&stat(context, &average, "promedio", "#4ade80", 2), 10, 0, 3, 1);
    page.attach(&stat(context, &missed.to_string(), "faltas", "#ffb340", 2), 7, 1, 3, 1);
    page.attach(&stat(context, &exam_days, &exam_name, "#ff5c85", 2), 10, 1, 3, 1);

    let now = Local::now().naive_local();
    let slots: Vec<Slot> = classes(state, now.weekday().number_from_monday())
        .iter()
        .map(|b| Slot {
            start: minutes(text(b, "start")) as f64,
            end: minutes(text(b, "end")) as f64,
            name: block_name(b).to_string(),
            detail: format!("{} – {} {}", text(b, "start"), text(b, "end"), text(b, "room")),
            color: if flag(b, "isBreak") { "#6b7089" } else { color_of(text(b, "subject")) },
        })
        .collect();
    let today = card("Tu día", "pasa el ratón por un bloque");
    empty(&today, slots.is_empty(), "Hoy no hay clases.");
    if !slots.is_empty() {
        today.append(&draw::timeline(&context.stage, slots, f64::from(now.hour() * 60 + now.minute())));
    }
    page.attach(&today, 0, 2, 13, 1);

    let flow = card("Próximas dos semanas", "● entregas y exámenes");
    flow.append(&draw::workload(&context.stage, workload(state)));
    page.attach(&flow, 0, 3, 13, 1);

    let recent = card("Lo siguiente", &format!("{} en total", tasks.len()));
    for task in tasks.iter().take(5) {
        recent.append(&task_item(task));
    }
    empty(&recent, tasks.is_empty(), "Nada pendiente. Disfruta el respiro.");
    page.attach(&recent, 0, 4, 8, 1);

    let goals = card("Asistencia", "faltas");
    let mut absences: Vec<&Value> = list(state, "absences").iter().collect();
    absences.sort_by(|a, b| number(b, "count").unwrap_or(0.0).total_cmp(&number(a, "count").unwrap_or(0.0)));
    for absence in absences.iter().take(5) {
        goals.append(&absence_item(absence));
    }
    empty(&goals, absences.is_empty(), "Aparece al cargar tu horario en el iPhone.");
    page.attach(&goals, 8, 4, 5, 1);

    let links = card("Accesos", "");
    let buttons = row_box(8);
    for (name, uri) in [("WhatsApp", "https://web.whatsapp.com"), ("Instagram", "https://www.instagram.com"),
                        ("Classroom", "https://classroom.google.com"), ("iCloud", "https://www.icloud.com")] {
        buttons.append(&chip(&format!("{name} ↗"), "chip", move || open_uri(uri)));
    }
    links.append(&buttons);
    page.attach(&links, 0, 5, 13, 1);
    page.upcast()
}

// ── Tareas ─────────────────────────────────────────────────────

fn fill_tasks(into: &gtk4::Box, state: &Value, filter: usize, query: &str) {
    while let Some(child) = into.first_child() {
        into.remove(&child);
    }
    let now = Local::now().naive_local();
    let query = query.to_lowercase();
    let due = |t: &Value| local_time(text(t, "due"));
    let mut shown: Vec<&Value> = match filter {
        3 => list(state, "tasks").iter().filter(|t| flag(t, "done")).rev().collect(),
        _ => pending(state),
    };
    shown.retain(|t| match filter {
        1 => due(t).is_some_and(|d| d.date() == now.date()),
        2 => due(t).is_some_and(|d| d < now + Duration::days(7)),
        _ => true,
    });
    shown.retain(|t| {
        query.is_empty() || format!("{} {}", text(t, "title"), text(t, "course")).to_lowercase().contains(&query)
    });
    for task in shown.iter().take(60) {
        into.append(&task_item(task));
    }
    if shown.is_empty() {
        into.append(&label("Nada por aquí.", "muted"));
    }
}

pub fn tasks(context: &Context, state: &Value) -> gtk4::Widget {
    let page = column(16);
    let bar = card("", "");
    let line = row_box(8);
    let items = column(6);
    let state = Rc::new(state.clone());
    let mut first: Option<gtk4::ToggleButton> = None;
    for (index, name) in ["Pendientes", "Hoy", "Semana", "Entregadas"].iter().enumerate() {
        let button = gtk4::ToggleButton::with_label(name);
        button.add_css_class("segment");
        match &first {
            Some(group) => button.set_group(Some(group)),
            None => first = Some(button.clone()),
        }
        button.set_active(context.filter.get() == index);
        let (filter, query, items, state) = (context.filter.clone(), context.query.clone(), items.clone(), state.clone());
        button.connect_toggled(move |button| {
            if button.is_active() {
                filter.set(index);
                fill_tasks(&items, &state, index, &query.borrow());
            }
        });
        line.append(&button);
    }
    let search = gtk4::SearchEntry::builder().placeholder_text("Buscar tarea o materia").hexpand(true).build();
    search.set_text(&context.query.borrow());
    let (filter, query, target, shared) = (context.filter.clone(), context.query.clone(), items.clone(), state.clone());
    search.connect_search_changed(move |search| {
        *query.borrow_mut() = search.text().to_string();
        fill_tasks(&target, &shared, filter.get(), &search.text());
    });
    line.append(&search);
    bar.append(&line);
    page.append(&bar);

    fill_tasks(&items, &state, context.filter.get(), &context.query.borrow());
    let all = card("", "");
    all.append(&items);
    page.append(&all);
    page.upcast()
}

// ── Escuela ────────────────────────────────────────────────────

/// Nota final si en lo pendiente sacas `grade`.
fn projected(points: f64, weight: f64, grade: f64) -> f64 {
    (points + grade * weight) / 100.0
}

fn course_card(context: &Context, course: &Value) -> gtk4::Box {
    let name = text(course, "subject");
    let average = number(course, "average");
    let card = card("", "");
    let line = row_box(16);
    line.append(&draw::ring(&context.stage, 92, average.unwrap_or(0.0) / 100.0, color_of(name),
                            average.map_or("—".into(), |a| format!("{a:.0}")), String::new()));
    let words = column(3);
    words.set_hexpand(true);
    words.set_valign(gtk4::Align::Center);
    words.append(&label(name, "heading"));
    words.append(&label(text(course, "outlook"), "muted"));
    line.append(&words);
    card.append(&line);

    // Simulador: mueve la nota de lo que falta y mira el resultado.
    if let (Some(points), Some(weight), Some(goal)) =
        (number(course, "points"), number(course, "pending"), number(course, "goal"))
        && weight > 0.0
    {
        let result = label("", "strong");
        let show = move |result: &gtk4::Label, grade: f64| {
            let total = projected(points, weight, grade);
            let color = if total + 1e-9 >= goal { "#4ade80" } else { "#ff5c85" };
            result.set_markup(&format!(
                "Si sacas <b>{grade:.0}</b> en lo que falta: <span foreground=\"{color}\"><b>{total:.1}</b></span>"
            ));
        };
        let start = average.unwrap_or(goal).round();
        show(&result, start);
        let scale = gtk4::Scale::with_range(gtk4::Orientation::Horizontal, 0.0, 100.0, 1.0);
        scale.set_value(start);
        scale.add_mark(goal, gtk4::PositionType::Bottom, Some("meta"));
        let target = result.clone();
        scale.connect_value_changed(move |scale| show(&target, scale.value()));
        card.append(&result);
        card.append(&scale);
    }
    card
}

pub fn school(context: &Context, state: &Value) -> gtk4::Widget {
    let now = Local::now().naive_local();
    let minute = i64::from(now.hour() * 60 + now.minute());
    let page = column(16);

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
            cell.append(&label(&format!("{} – {}", text(block, "start"), text(block, "end")), "muted"));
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

    let courses = grid();
    let with_grades = list(state, "grades");
    for (index, course) in with_grades.iter().enumerate() {
        courses.attach(&course_card(context, course), (index % 2) as i32, (index / 2) as i32, 1, 1);
    }
    page.append(&courses);
    if with_grades.is_empty() {
        let none = card("Calificaciones", "");
        none.append(&label("Agrega rubros en el iPhone y aquí podrás simular tu nota.", "muted"));
        page.append(&none);
    }

    let lower = grid();
    let next = card("Exámenes", "próximos");
    for exam in exams(state) {
        let left = days_left(text(exam, "date")).unwrap_or(0);
        let date = NaiveDate::parse_from_str(text(exam, "date"), "%Y-%m-%d").map(date_name).unwrap_or_default();
        let note = match left { 0 => "Hoy".to_string(), 1 => "Mañana".into(), n => format!("en {n} días") };
        next.append(&item(&initial(text(exam, "subject")), "#ffb340", text(exam, "subject"),
                          &format!("{date} · {}", text(exam, "time")), Some(tag(&note, "pill amber"))));
    }
    empty(&next, exams(state).is_empty(), "Todo tranquilo.");
    lower.attach(&next, 0, 0, 1, 1);
    let absences = card("Asistencia", "faltas");
    for absence in list(state, "absences") {
        absences.append(&absence_item(absence));
    }
    empty(&absences, list(state, "absences").is_empty(), "Sin materias todavía.");
    lower.attach(&absences, 1, 0, 1, 1);
    page.append(&lower);
    page.upcast()
}

// ── Agenda ─────────────────────────────────────────────────────

pub fn agenda(_context: &Context, state: &Value) -> gtk4::Widget {
    let page = grid();
    let reminders = card("Recordatorios", "");
    reminders.set_valign(gtk4::Align::Start);
    for reminder in list(state, "reminders") {
        let due = local_time(text(reminder, "due")).map(|d| format!(" · {}", date_name(d.date()))).unwrap_or_default();
        reminders.append(&item("○", color_of(text(reminder, "list")), text(reminder, "title"),
                               &format!("{}{due}", text(reminder, "list")), None));
    }
    empty(&reminders, list(state, "reminders").is_empty(), "Sin recordatorios.");
    page.attach(&reminders, 0, 0, 2, 1);

    let now = Local::now().naive_local();
    let mut events: Vec<(NaiveDateTime, &Value)> = list(state, "events")
        .iter()
        .filter(|e| local_time(text(e, "end")).is_some_and(|end| end >= now))
        .filter_map(|e| Some((local_time(text(e, "start"))?, e)))
        .collect();
    events.sort_by_key(|e| e.0);
    let days = column(16);
    let mut day: Option<(NaiveDate, gtk4::Box)> = None;
    for (start, event) in &events {
        if day.as_ref().is_none_or(|(date, _)| *date != start.date()) {
            let section = card(&date_name(start.date()), "");
            days.append(&section);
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
        days.append(&none);
    }
    page.attach(&days, 2, 0, 3, 1);
    page.upcast()
}

// ── Archivos ───────────────────────────────────────────────────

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
            if let Ok((length, mut file)) = opened
                && let Err(error) = store.save("para-iphone", &name, &mut file, length)
            {
                eprintln!("no se pudo copiar {name}: {error}");
            }
        }
    });
}

pub fn files(context: &Context, _state: &Value) -> gtk4::Widget {
    let page = column(16);
    let store = &context.store;

    let drop = card("", "");
    drop.add_css_class("drop");
    let mark = tag("⬆", "big-mark");
    mark.set_xalign(0.5);
    drop.append(&mark);
    let title = label("Suelta archivos para mandarlos al iPhone", "heading");
    title.set_xalign(0.5);
    drop.append(&title);
    let (window, shared) = (context.window.clone(), store.clone());
    let choose = chip("Elegir archivos", "solid", move || {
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
    choose.set_halign(gtk4::Align::Center);
    drop.append(&choose);
    for file in store.listing("para-iphone").iter().take(8) {
        drop.append(&item("↑", "#4aa3ff", &file.name, &size_text(file.size), Some(tag("esperando", "pill"))));
    }
    let target = gtk4::DropTarget::new(gdk::FileList::static_type(), gdk::DragAction::COPY);
    let shared = store.clone();
    target.connect_drop(move |_, value, _, _| {
        let Ok(files) = value.get::<gdk::FileList>() else { return false };
        send(&shared, files.files().iter().filter_map(|f| f.path()).collect());
        true
    });
    drop.add_controller(target);
    page.append(&drop);

    let photos = store.listing("fotos");
    let gallery = card("Fotos del iPhone", &photos.len().to_string());
    let flow = gtk4::FlowBox::builder().selection_mode(gtk4::SelectionMode::None)
        .max_children_per_line(7).min_children_per_line(3).column_spacing(10).row_spacing(10).homogeneous(true).build();
    for photo in photos.iter().take(28) {
        let Ok(small) = gtk4::gdk_pixbuf::Pixbuf::from_file_at_scale(&photo.path, 280, 280, true) else { continue };
        let format = if small.has_alpha() { gdk::MemoryFormat::R8g8b8a8 } else { gdk::MemoryFormat::R8g8b8 };
        let texture = gdk::MemoryTexture::new(small.width(), small.height(), format, &small.read_pixel_bytes(),
                                              small.rowstride() as usize);
        let picture = gtk4::Picture::for_paintable(&texture);
        picture.set_content_fit(gtk4::ContentFit::Cover);
        picture.set_overflow(gtk4::Overflow::Hidden);
        picture.add_css_class("thumb");
        picture.set_size_request(104, 104);
        let button = gtk4::Button::builder().child(&picture).tooltip_text(&photo.name).build();
        button.add_css_class("plain");
        let path = photo.path.clone();
        button.connect_clicked(move |_| open_path(&path));
        flow.insert(&button, -1);
    }
    gallery.append(&flow);
    empty(&gallery, photos.is_empty(), "En el iPhone: Compartir › Fotos.");
    let path = store.root.join("fotos");
    gallery.append(&chip("Abrir carpeta", "chip", move || open_path(&path)));
    page.append(&gallery);

    let received = store.listing("archivos");
    let card = card("Archivos del iPhone", &received.len().to_string());
    for file in received.iter().take(20) {
        card.append(&item("↓", "#4ade80", &file.name, &size_text(file.size), None));
    }
    empty(&card, received.is_empty(), "Nada todavía.");
    // Solo se abre la carpeta: abrir un archivo recibido podría ejecutarlo.
    let path = store.root.join("archivos");
    card.append(&chip("Abrir carpeta", "chip", move || open_path(&path)));
    page.append(&card);
    page.upcast()
}

// ── Vincular ───────────────────────────────────────────────────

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

pub fn pair(context: &Context, _state: &Value) -> gtk4::Widget {
    let page = grid();
    let address = format!("{}:{PORT}", store::lan_address());
    let code = &context.store.code;

    let qr = card("Escanea desde el iPhone", "");
    if let Some(texture) = qr_texture(&format!("uranio://pair?host={address}&code={code}")) {
        let picture = gtk4::Picture::for_paintable(&texture);
        picture.set_size_request(250, 250);
        picture.set_halign(gtk4::Align::Center);
        picture.set_overflow(gtk4::Overflow::Hidden);
        picture.add_css_class("thumb");
        qr.append(&picture);
    }
    qr.append(&label("Contiene tu código: no lo compartas.", "muted"));
    page.attach(&qr, 0, 0, 1, 1);

    let how = card("En tres pasos", "misma red Wi-Fi");
    for (step, words) in [("1", "Abre Uranio en el iPhone."),
                          ("2", "Toca «Vincular tu PC» y luego «Escanear QR»."),
                          ("3", "Listo: se sincroniza cada vez que la abres.")] {
        how.append(&item(step, "#4aa3ff", words, "", None));
    }
    for (name, value) in [("A mano · dirección", address.as_str()), ("Código", code.as_str())] {
        how.append(&label(name, "muted"));
        let value = label(value, "number");
        value.set_selectable(true);
        how.append(&value);
    }
    page.attach(&how, 1, 0, 1, 1);
    page.upcast()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn simulator_projects_the_final_grade() {
        // 80 en un rubro de 40 %; con 63.33 en el 60 % restante se llega a 70.
        assert!((projected(3200.0, 60.0, 190.0 / 3.0) - 70.0).abs() < 1e-9);
    }
}

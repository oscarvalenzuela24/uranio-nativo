//! El contenido de cada página: secciones con aire, filas finas y poco color.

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
const ACCENT: &str = "#8db6ff";
const GREEN: &str = "#86d4a6";
const AMBER: &str = "#efbb72";
const RED: &str = "#f4849a";
const GRAY: &str = "#7c8190";
/// Los tonos por materia del iPhone, en el mismo orden pero más apagados.
pub const COLORS: [&str; 13] = ["#6fa8ff", "#bb9cf5", "#f08aa4", "#eeb36b", "#7ccf9f", "#74c5d8", "#959cf7", "#e2cc74",
                                ACCENT, GREEN, AMBER, RED, GRAY];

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

/// Una sola línea que se recorta con puntos si no cabe.
fn short(content: &str, class: &str) -> gtk4::Label {
    let label = tag(content, class);
    label.set_ellipsize(gtk4::pango::EllipsizeMode::End);
    label
}

pub fn row_box(spacing: i32) -> gtk4::Box {
    gtk4::Box::new(gtk4::Orientation::Horizontal, spacing)
}

pub fn column(spacing: i32) -> gtk4::Box {
    gtk4::Box::new(gtk4::Orientation::Vertical, spacing)
}

pub fn color_class(color: &str) -> String {
    format!("k{}", color.trim_start_matches('#'))
}

/// Franja vertical con el color de la materia o el calendario.
fn bar(color: &str) -> gtk4::Box {
    let bar = column(0);
    bar.add_css_class("bar");
    bar.add_css_class(&color_class(color));
    bar
}

fn dot(color: &str) -> gtk4::Box {
    let dot = column(0);
    dot.add_css_class("dot");
    dot.add_css_class(&color_class(color));
    dot.set_valign(gtk4::Align::Center);
    dot.set_halign(gtk4::Align::Center);
    dot
}

fn rule() -> gtk4::Box {
    let rule = column(0);
    rule.add_css_class("rule");
    rule
}

/// Título de sección y, debajo, su contenido.
fn section(title: &str, end: Option<gtk4::Widget>) -> gtk4::Box {
    let section = column(10);
    let head = row_box(10);
    head.add_css_class("section-head");
    let name = label(title, "section");
    name.set_hexpand(true);
    head.append(&name);
    if let Some(end) = end {
        head.append(&end);
    }
    section.append(&head);
    section
}

fn link(title: &str, action: impl Fn() + 'static) -> gtk4::Button {
    let button = chip(title, "more", action);
    button.set_valign(gtk4::Align::Center);
    button
}

/// Fila: franja de color, título con detalle y un dato a la derecha.
fn item(color: &str, title: &str, detail: &str, end: Option<gtk4::Label>) -> gtk4::Box {
    let line = row_box(14);
    line.add_css_class("line");
    line.append(&bar(color));
    let words = column(2);
    words.set_hexpand(true);
    words.set_valign(gtk4::Align::Center);
    let title_label = short(title, "strong");
    title_label.set_tooltip_text(Some(title));
    words.append(&title_label);
    if !detail.is_empty() {
        words.append(&short(detail, "muted"));
    }
    line.append(&words);
    if let Some(end) = end {
        line.append(&end);
    }
    line
}

/// Quita la raya de la última fila de una lista.
fn finish(rows: &gtk4::Box) {
    let mut last = rows.last_child();
    while let Some(widget) = last {
        if widget.has_css_class("line") {
            widget.add_css_class("last");
            return;
        }
        last = widget.first_child();
    }
}

fn color_of(name: &str) -> &'static str {
    COLORS[name.chars().map(|c| c as usize).sum::<usize>() % 8]
}

fn chip(title: &str, class: &str, action: impl Fn() + 'static) -> gtk4::Button {
    let button = gtk4::Button::with_label(title);
    button.add_css_class(class);
    button.set_halign(gtk4::Align::Start);
    button.connect_clicked(move |_| action());
    button
}

/// Dos columnas con hueco generoso.
fn columns() -> gtk4::Grid {
    gtk4::Grid::builder().column_spacing(40).row_spacing(32).column_homogeneous(true).build()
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
    let _ = gio::AppInfo::launch_default_for_uri(uri, Some(&context));
}

fn open_path(path: &Path) {
    open_uri(&gio::File::for_path(path).uri());
}

/// «Hoy 18:00», «Mañana», «jue 31»: lo justo para una columna.
fn due_text(due: NaiveDateTime, now: NaiveDateTime) -> (String, &'static str) {
    let days = (due.date() - now.date()).num_days();
    if due < now {
        let late = (now - due).num_days();
        return (if late == 0 { "Vencida hoy".into() } else { format!("Hace {}", plural(late as usize, "día", "días")) }, "num red");
    }
    match days {
        0 => (format!("Hoy {}", due.format("%H:%M")), "num amber"),
        1 => (format!("Mañana {}", due.format("%H:%M")), "num amber"),
        2..=6 => (format!("{} {}", short_day(due.date()), due.format("%H:%M")), "num muted"),
        _ => (format!("{} {}", due.day(), MONTHS[due.month0() as usize].chars().take(3).collect::<String>()), "num muted"),
    }
}

fn task_item(task: &Value) -> gtk4::Widget {
    let course = match text(task, "course") {
        "" => "Personal",
        name => name,
    };
    let due = local_time(text(task, "due"));
    let end = if flag(task, "done") {
        Some(tag("Entregada", "green"))
    } else {
        due.map(|due| {
            let (words, class) = due_text(due, Local::now().naive_local());
            let end = tag(&words, class);
            end.set_tooltip_text(Some(&format!("{} · {}", date_name(due.date()), due.format("%H:%M"))));
            end
        })
    };
    let line = item(color_of(course), text(task, "title"), course, end);
    let link = text(task, "link").to_string();
    if !link.starts_with("https://") {
        return line.upcast();
    }
    let button = gtk4::Button::builder().child(&line).build();
    button.add_css_class("row");
    button.connect_clicked(move |_| open_uri(&link));
    button.upcast()
}

fn absence_item(absence: &Value) -> gtk4::Box {
    let count = number(absence, "count").unwrap_or(0.0);
    let limit = number(absence, "limit").unwrap_or(0.0);
    let used = if limit > 0.0 { count / limit } else { 0.0 };
    let line = column(8);
    line.add_css_class("line");
    let head = row_box(8);
    let name = short(text(absence, "subject"), "strong");
    name.set_hexpand(true);
    head.append(&name);
    head.append(&tag(&format!("{count} de {limit}"), "num muted"));
    line.append(&head);
    let bar = gtk4::ProgressBar::new();
    bar.set_fraction(used.clamp(0.0, 1.0));
    bar.add_css_class(if used >= 0.8 { "red" } else if used >= 0.5 { "amber" } else { "green" });
    line.append(&bar);
    line
}

// ── lo que pasa cada día ───────────────────────────────────────

/// Algo con hora en un día concreto, en minutos desde medianoche.
struct Moment {
    start: i64,
    end: i64,
    title: String,
    detail: String,
    color: &'static str,
    kind: Kind,
}

#[derive(Clone, Copy, PartialEq)]
enum Kind {
    Class,
    Break,
    Exam,
    Event,
    AllDay,
    Task,
}

fn event_color(event: &Value) -> &'static str {
    match text(event, "calendar") {
        store::PETA => GREEN,
        name => color_of(name),
    }
}

/// Clases, exámenes, eventos y entregas de un día, en orden.
fn moments(state: &Value, day: NaiveDate) -> Vec<Moment> {
    let key = day.format("%Y-%m-%d").to_string();
    let mut found = Vec::new();
    for exam in list(state, "exams").iter().filter(|x| text(x, "date") == key) {
        let start = minutes(text(exam, "time"));
        found.push(Moment { start, end: start + 60, title: format!("Examen: {}", text(exam, "subject")),
                            detail: String::new(), color: AMBER, kind: Kind::Exam });
    }
    if found.is_empty() {
        // En día de examen no hay horario regular.
        for block in classes(state, day.weekday().number_from_monday()) {
            let rest = flag(block, "isBreak");
            found.push(Moment {
                start: minutes(text(block, "start")),
                end: minutes(text(block, "end")),
                title: block_name(block).to_string(),
                detail: text(block, "room").to_string(),
                color: if rest { GRAY } else { color_of(text(block, "subject")) },
                kind: if rest { Kind::Break } else { Kind::Class },
            });
        }
    }
    for (start, end, event) in store::events(state).into_iter().filter(|(start, ..)| start.date() == day) {
        let all_day = flag(event, "allDay");
        let minute = |t: NaiveDateTime| i64::from(t.hour() * 60 + t.minute());
        found.push(Moment {
            start: if all_day { 0 } else { minute(start) },
            end: if all_day || end.date() > day { 24 * 60 } else { minute(end) },
            title: text(event, "title").to_string(),
            detail: text(event, "calendar").to_string(),
            color: event_color(event),
            kind: if all_day { Kind::AllDay } else { Kind::Event },
        });
    }
    for task in pending(state) {
        if let Some(due) = local_time(text(task, "due")).filter(|d| d.date() == day) {
            let minute = i64::from(due.hour() * 60 + due.minute());
            found.push(Moment { start: minute, end: minute, title: text(task, "title").to_string(),
                                detail: "Entrega".into(), color: RED, kind: Kind::Task });
        }
    }
    found.sort_by_key(|m| (m.kind != Kind::AllDay, m.start, m.end));
    found
}

fn clock_text(minute: i64) -> String {
    format!("{}:{:02}", minute / 60, minute % 60)
}

fn relative_day(day: NaiveDate) -> String {
    match (day - Local::now().date_naive()).num_days() {
        0 => "hoy".into(),
        1 => "mañana".into(),
        _ => date_name(day),
    }
}

/// Días que lleva vencida una tarea antes de pasar a «Atrasadas».
const STALE_DAYS: i64 = 7;

#[derive(Clone, Copy, PartialEq, Debug)]
enum Urgency {
    Now,
    Week,
    Later,
    Undated,
    Stale,
}

fn urgency(due: Option<NaiveDateTime>, now: NaiveDateTime) -> Urgency {
    match due.map(|due| due - now) {
        None => Urgency::Undated,
        Some(left) if left < -Duration::days(STALE_DAYS) => Urgency::Stale,
        Some(left) if left < Duration::days(2) => Urgency::Now,
        Some(left) if left < Duration::days(7) => Urgency::Week,
        Some(_) => Urgency::Later,
    }
}

fn tasks_in(state: &Value, wanted: Urgency) -> Vec<&Value> {
    let now = Local::now().naive_local();
    pending(state).into_iter().filter(|t| urgency(local_time(text(t, "due")), now) == wanted).collect()
}

fn plural(count: usize, one: &str, many: &str) -> String {
    format!("{count} {}", if count == 1 { one } else { many })
}

/// Cifras de la barra lateral, en el orden de las páginas.
pub fn badges(store: &Store, state: &Value) -> [usize; 5] {
    [0, pending(state).len() - tasks_in(state, Urgency::Stale).len(), 0, 0, store.listing("para-iphone").len()]
}

/// Cuándo llegó lo último del iPhone.
pub fn sync_text(state: &Value) -> (String, &'static str) {
    let now = Local::now().timestamp();
    match state.get("syncedAt").and_then(Value::as_i64).map(|t| (now - t).max(0) / 60) {
        None => ("Sin vincular".into(), GRAY),
        Some(0) => ("Recién sincronizado".into(), GREEN),
        Some(m) if m < 60 => (format!("Hace {m} min"), GREEN),
        Some(m) if m < 24 * 60 => (format!("Hace {} h", m / 60), GREEN),
        Some(m) => (format!("Hace {}", plural((m / 1440) as usize, "día", "días")), AMBER),
    }
}

// ── Inicio ─────────────────────────────────────────────────────

/// Lo que toca ahora o lo siguiente, con la cuenta a la derecha.
fn hero(state: &Value) -> gtk4::Box {
    let now = Local::now().naive_local();
    let minute = i64::from(now.hour() * 60 + now.minute());
    let timed = |day: NaiveDate| -> Vec<Moment> {
        moments(state, day).into_iter().filter(|m| m.kind != Kind::AllDay).collect()
    };
    let today = timed(now.date());
    let current = today.iter().find(|m| m.start <= minute && minute < m.end);
    let next = today.iter().find(|m| m.kind != Kind::Break && m.start > minute);
    let coming = (1..14).find_map(|offset| {
        let day = now.date() + Duration::days(offset);
        timed(day).into_iter().find(|m| m.kind != Kind::Break).map(|m| (day, m))
    });

    let mut done = None;
    let (over, color, title, under, big, small) = if let Some(m) = current {
        done = Some((minute - m.start) as f64 / (m.end - m.start).max(1) as f64);
        let after = next.map_or_else(|| format!("Termina a las {}", clock_text(m.end)),
                                     |n| format!("Después, {} a las {}", n.title, clock_text(n.start)));
        let under = if m.kind == Kind::Class && !m.detail.is_empty() { format!("{} · {after}", m.detail) } else { after };
        ("Ahora", m.color, m.title.clone(), under, (m.end - minute).to_string(), "min restantes")
    } else if let Some(m) = next {
        let wait = m.start - minute;
        let (big, small) = if wait < 100 { (wait.to_string(), "minutos") } else { ((wait / 60).to_string(), "horas") };
        ("A continuación", m.color, m.title.clone(), format!("Hoy a las {}", clock_text(m.start)), big, small)
    } else if let Some((day, m)) = &coming {
        let wait = (day.and_hms_opt(0, 0, 0).unwrap_or(now) - now).num_minutes() + m.start;
        let (big, small) = if wait < 48 * 60 { ((wait / 60).to_string(), "horas") } else { ((wait / 1440).to_string(), "días") };
        let when = relative_day(*day);
        let when = when[..1].to_uppercase() + &when[1..];
        ("A continuación", m.color, m.title.clone(), format!("{when} a las {}", clock_text(m.start)), big, small)
    } else {
        ("Hoy", GREEN, "Nada en la agenda".into(), "Buen momento para adelantar tareas".into(), String::new(), "")
    };

    let hero = column(18);
    let line = row_box(24);
    let words = column(4);
    words.set_hexpand(true);
    words.set_valign(gtk4::Align::End);
    let head = row_box(8);
    head.append(&dot(color));
    // «Peta: Tirón» se lee mejor como origen y título.
    let (origin, title) = title.split_once(": ").map_or(("", title.as_str()), |(origin, title)| (origin, title));
    head.append(&tag(&if origin.is_empty() { over.to_string() } else { format!("{over} · {origin}") }, "muted"));
    words.append(&head);
    words.append(&label(title, "hero"));
    words.append(&label(&under, "muted"));
    line.append(&words);
    if !big.is_empty() {
        let count = column(0);
        count.set_valign(gtk4::Align::End);
        let big = tag(&big, "count");
        big.set_xalign(1.0);
        count.append(&big);
        let small = tag(small, "muted");
        small.set_xalign(1.0);
        count.append(&small);
        line.append(&count);
    }
    hero.append(&line);
    if let Some(done) = done {
        let progress = gtk4::ProgressBar::new();
        progress.set_fraction(done);
        hero.append(&progress);
    }
    hero
}

fn day_slots(state: &Value, day: NaiveDate) -> Vec<Slot> {
    moments(state, day)
        .into_iter()
        .filter(|m| !matches!(m.kind, Kind::AllDay | Kind::Task))
        .map(|m| Slot {
            start: m.start as f64,
            end: m.end as f64,
            detail: format!("{} – {} {}", clock_text(m.start), clock_text(m.end), m.detail),
            name: m.title,
            color: m.color,
        })
        .collect()
}

fn workload(state: &Value) -> Vec<Day> {
    let today = Local::now().date_naive();
    (0..14)
        .map(|offset| {
            let day = today + Duration::days(offset);
            let all = moments(state, day);
            let class_minutes: i64 = all.iter().filter(|m| m.kind == Kind::Class).map(|m| m.end - m.start).sum();
            Day {
                short: format!("{} {}", short_day(day), day.day()),
                long: date_name(day),
                hours: class_minutes as f64 / 60.0,
                due: all.into_iter().filter(|m| matches!(m.kind, Kind::Exam | Kind::Task)).map(|m| m.title).collect(),
            }
        })
        .collect()
}

fn short_day(day: NaiveDate) -> String {
    date_name(day).chars().take(3).collect()
}

/// Siete columnas con lo de cada día; las clases se resumen en una línea.
fn week(context: &Context, state: &Value) -> gtk4::Box {
    let days = row_box(0);
    days.set_homogeneous(true);
    let today = Local::now().date_naive();
    for offset in 0..7 {
        let day = today + Duration::days(offset);
        let cell = column(7);
        cell.set_valign(gtk4::Align::Start);
        let head = column(0);
        head.append(&tag(&if offset == 0 { "hoy".to_string() } else { short_day(day) }, if offset == 0 { "accent" } else { "muted" }));
        head.append(&tag(&day.day().to_string(), "number"));
        cell.append(&head);

        let all = moments(state, day);
        let lessons = all.iter().filter(|m| m.kind == Kind::Class).count();
        let rest: Vec<&Moment> = all.iter().filter(|m| !matches!(m.kind, Kind::Class | Kind::Break)).collect();
        for moment in rest.iter().take(3) {
            let entry = row_box(6);
            entry.append(&dot(moment.color));
            let name = short(moment.title.trim_start_matches("Peta: "), "");
            name.set_hexpand(true);
            entry.append(&name);
            let when = if moment.kind == Kind::AllDay { "Todo el día".to_string() } else { clock_text(moment.start) };
            entry.set_tooltip_text(Some(&format!("{}\n{when}", moment.title)));
            cell.append(&entry);
        }
        if rest.len() > 3 {
            cell.append(&short(&format!("{} más", rest.len() - 3), "muted"));
        }
        if lessons > 0 {
            cell.append(&short(&plural(lessons, "clase", "clases"), "muted"));
        }
        let button = gtk4::Button::builder().child(&cell).build();
        button.add_css_class("day");
        match offset {
            0 => button.add_css_class("today"),
            1 => button.add_css_class("after"),
            _ => {}
        }
        let go = context.go.clone();
        button.connect_clicked(move |_| go(3));
        days.append(&button);
    }
    days
}

fn figure(value: &str, caption: &str) -> gtk4::Box {
    let figure = column(0);
    figure.append(&tag(value, "number"));
    figure.append(&short(caption, "muted"));
    figure
}

/// Solo las cifras que existen: sin datos no aparecen.
fn figures(state: &Value) -> Option<gtk4::Box> {
    let line = row_box(24);
    line.set_homogeneous(true);
    let grades: Vec<f64> = list(state, "grades").iter().filter_map(|g| number(g, "average")).collect();
    if !grades.is_empty() {
        line.append(&figure(&format!("{:.1}", grades.iter().sum::<f64>() / grades.len() as f64), "promedio"));
    }
    let absences = list(state, "absences");
    if !absences.is_empty() {
        let missed = absences.iter().filter_map(|a| number(a, "count")).fold(0.0, |a, b| a + b);
        line.append(&figure(&missed.to_string(), "faltas"));
    }
    if let Some((exam, days)) = exams(state).first().and_then(|x| Some((*x, days_left(text(x, "date"))?))) {
        let unit = if days == 1 { "día" } else { "días" };
        line.append(&figure(&days.to_string(), &format!("{unit} para {}", text(exam, "subject"))));
    }
    line.first_child().map(|_| line)
}

pub fn home(context: &Context, state: &Value) -> gtk4::Widget {
    let page = column(30);
    page.append(&hero(state));

    let now = Local::now().naive_local();
    let slots = day_slots(state, now.date());
    let minute = f64::from(now.hour() * 60 + now.minute());
    if slots.iter().any(|slot| slot.end > minute) {
        page.append(&draw::timeline(&context.stage, slots, minute));
    }
    page.append(&rule());
    page.append(&week(context, state));
    page.append(&rule());

    let lower = columns();
    let go = context.go.clone();
    let (urgent, stale) = (tasks_in(state, Urgency::Now), tasks_in(state, Urgency::Stale).len());
    let mut shown = urgent.clone();
    for group in [Urgency::Week, Urgency::Later, Urgency::Undated] {
        shown.extend(tasks_in(state, group));
    }
    let all = link("Ver todas", move || go(1));
    let tasks = section("Tareas", Some(all.upcast()));
    let rows = column(0);
    for task in shown.iter().take(urgent.len().clamp(5, 7)) {
        rows.append(&task_item(task));
    }
    finish(&rows);
    if shown.is_empty() {
        rows.append(&label("Todo entregado.", "muted"));
    }
    tasks.append(&rows);
    if stale > 0 {
        tasks.append(&label(&format!("{} sin contar aquí", plural(stale, "atrasada de antes", "atrasadas de antes")), "faint"));
    }
    lower.attach(&tasks, 0, 0, 3, 1);

    let side = column(28);
    if let Some(figures) = figures(state) {
        let school = section("Escuela", None);
        school.append(&figures);
        side.append(&school);
    }
    let share = section("Enviar al iPhone", None);
    share.append(&drop_zone(context, true));
    side.append(&share);
    let shortcuts = section("Accesos", None);
    let buttons = gtk4::Grid::builder().column_spacing(8).row_spacing(8).column_homogeneous(true).build();
    for (index, (name, uri)) in [("WhatsApp", "https://web.whatsapp.com"), ("Instagram", "https://www.instagram.com"),
                        ("Classroom", "https://classroom.google.com"), ("iCloud", "https://www.icloud.com")].into_iter().enumerate() {
        let button = chip(name, "chip", move || open_uri(uri));
        button.set_halign(gtk4::Align::Fill);
        buttons.attach(&button, index as i32 % 2, index as i32 / 2, 1, 1);
    }
    shortcuts.append(&buttons);
    side.append(&shortcuts);
    lower.attach(&side, 3, 0, 2, 1);
    page.append(&lower);
    page.upcast()
}

// ── Tareas ─────────────────────────────────────────────────────

const GROUPS: [(Urgency, &str); 5] = [
    (Urgency::Now, "Urgente"),
    (Urgency::Week, "Esta semana"),
    (Urgency::Later, "Más adelante"),
    (Urgency::Undated, "Sin fecha"),
    (Urgency::Stale, "Atrasadas de antes"),
];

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
        2 => due(t).is_some_and(|d| d.date() >= now.date() && d < now + Duration::days(7)),
        _ => true,
    });
    shown.retain(|t| {
        query.is_empty() || format!("{} {}", text(t, "title"), text(t, "course")).to_lowercase().contains(&query)
    });
    if shown.is_empty() {
        into.append(&label("Nada por aquí.", "muted"));
        return;
    }
    let rows_of = |tasks: &[&Value]| {
        let rows = column(0);
        for task in tasks.iter().take(60) {
            rows.append(&task_item(task));
        }
        finish(&rows);
        rows
    };
    if filter != 0 {
        into.append(&rows_of(&shown));
        return;
    }
    for (group, name) in GROUPS {
        let members: Vec<&Value> = shown.iter().copied().filter(|t| urgency(due(t), now) == group).collect();
        if members.is_empty() {
            continue;
        }
        if group == Urgency::Stale {
            // Lo de otro corte no estorba, pero sigue a un clic.
            into.append(&gtk4::Expander::builder().label(format!("{name}  {}", members.len()))
                .child(&rows_of(&members)).expanded(!query.is_empty()).build());
        } else {
            let part = section(name, Some(tag(&members.len().to_string(), "num muted").upcast()));
            part.append(&rows_of(&members));
            into.append(&part);
        }
    }
}

pub fn tasks(context: &Context, state: &Value) -> gtk4::Widget {
    let page = column(26);
    let line = row_box(14);
    let items = column(28);
    let state = Rc::new(state.clone());
    let segments = row_box(2);
    segments.add_css_class("segments");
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
        segments.append(&button);
    }
    line.append(&segments);
    let space = column(0);
    space.set_hexpand(true);
    line.append(&space);
    let search = gtk4::SearchEntry::builder().placeholder_text("Buscar").width_chars(22).build();
    search.set_text(&context.query.borrow());
    let (filter, query, target, shared) = (context.filter.clone(), context.query.clone(), items.clone(), state.clone());
    search.connect_search_changed(move |search| {
        *query.borrow_mut() = search.text().to_string();
        fill_tasks(&target, &shared, filter.get(), &search.text());
    });
    line.append(&search);
    page.append(&line);
    fill_tasks(&items, &state, context.filter.get(), &context.query.borrow());
    page.append(&items);
    page.upcast()
}

// ── Escuela ────────────────────────────────────────────────────

/// Nota final si en lo pendiente sacas `grade`.
fn projected(points: f64, weight: f64, grade: f64) -> f64 {
    (points + grade * weight) / 100.0
}

fn course_card(course: &Value) -> gtk4::Box {
    let name = text(course, "subject");
    let average = number(course, "average");
    let panel = column(12);
    panel.add_css_class("panel");
    let line = row_box(14);
    line.append(&bar(color_of(name)));
    let words = column(2);
    words.set_hexpand(true);
    words.set_valign(gtk4::Align::Center);
    words.append(&short(name, "strong"));
    words.append(&short(text(course, "outlook"), "muted"));
    line.append(&words);
    line.append(&tag(&average.map_or("—".into(), |a| format!("{a:.0}")), "number"));
    panel.append(&line);

    // Simulador: mueve la nota de lo que falta y mira el resultado.
    if let (Some(points), Some(weight), Some(goal)) =
        (number(course, "points"), number(course, "pending"), number(course, "goal"))
        && weight > 0.0
    {
        let result = label("", "muted");
        let show = move |result: &gtk4::Label, grade: f64| {
            let total = projected(points, weight, grade);
            let color = if total + 1e-9 >= goal { GREEN } else { RED };
            result.set_markup(&format!(
                "Con <b>{grade:.0}</b> en lo que falta terminas en <span foreground=\"{color}\"><b>{total:.1}</b></span>"
            ));
        };
        let start = average.unwrap_or(goal).round();
        show(&result, start);
        let scale = gtk4::Scale::with_range(gtk4::Orientation::Horizontal, 0.0, 100.0, 1.0);
        scale.set_value(start);
        scale.add_mark(goal, gtk4::PositionType::Bottom, Some("meta"));
        let target = result.clone();
        scale.connect_value_changed(move |scale| show(&target, scale.value()));
        panel.append(&result);
        panel.append(&scale);
    }
    panel
}

fn timetable(state: &Value, now: NaiveDateTime) -> gtk4::Box {
    let minute = i64::from(now.hour() * 60 + now.minute());
    let days = row_box(8);
    days.set_homogeneous(true);
    for day in 1..=5u32 {
        let today = now.weekday().number_from_monday() == day;
        let cells = column(5);
        cells.append(&label(DAYS[day as usize - 1], if today { "accent" } else { "muted" }));
        for block in classes(state, day) {
            let cell = row_box(9);
            cell.add_css_class("block");
            if today && minutes(text(block, "start")) <= minute && minute < minutes(text(block, "end")) {
                cell.add_css_class("live");
            }
            cell.append(&bar(if flag(block, "isBreak") { GRAY } else { color_of(text(block, "subject")) }));
            let words = column(1);
            words.append(&short(block_name(block), if flag(block, "isBreak") { "muted" } else { "strong" }));
            let when = format!("{} – {}", text(block, "start"), text(block, "end"));
            words.append(&short(&when, "num muted"));
            let room = text(block, "room");
            cell.set_tooltip_text(Some(&format!("{}\n{when} {room}", block_name(block))));
            cell.append(&words);
            cells.append(&cell);
        }
        days.append(&cells);
    }
    days
}

pub fn school(context: &Context, state: &Value) -> gtk4::Widget {
    let page = column(32);
    if !list(state, "schedule").is_empty() {
        let week = section("Horario", None);
        week.append(&timetable(state, Local::now().naive_local()));
        page.append(&week);
    }

    let with_grades = list(state, "grades");
    if !with_grades.is_empty() {
        let grades = section("Calificaciones", None);
        let courses = gtk4::Grid::builder().column_spacing(12).row_spacing(12).column_homogeneous(true).build();
        for (index, course) in with_grades.iter().enumerate() {
            courses.attach(&course_card(course), (index % 2) as i32, (index / 2) as i32, 1, 1);
        }
        grades.append(&courses);
        page.append(&grades);
    }

    let lower = columns();
    let mut place = 0;
    if !exams(state).is_empty() {
        let next = section("Exámenes", None);
        let rows = column(0);
        for exam in exams(state) {
            let left = days_left(text(exam, "date")).unwrap_or(0);
            let date = NaiveDate::parse_from_str(text(exam, "date"), "%Y-%m-%d").map(date_name).unwrap_or_default();
            let note = match left { 0 => "Hoy".to_string(), 1 => "Mañana".into(), n => format!("{n} días") };
            rows.append(&item(color_of(text(exam, "subject")), text(exam, "subject"),
                              &format!("{date} · {}", text(exam, "time")),
                              Some(tag(&note, if left < 3 { "num amber" } else { "num muted" }))));
        }
        finish(&rows);
        next.append(&rows);
        lower.attach(&next, place, 0, 1, 1);
        place += 1;
    }
    let mut absences: Vec<&Value> = list(state, "absences").iter().collect();
    absences.sort_by(|a, b| number(b, "count").unwrap_or(0.0).total_cmp(&number(a, "count").unwrap_or(0.0)));
    if !absences.is_empty() {
        let missed = section("Faltas", None);
        let rows = column(0);
        for absence in absences {
            rows.append(&absence_item(absence));
        }
        finish(&rows);
        missed.append(&rows);
        lower.attach(&missed, place, 0, 1, 1);
        place += 1;
    }
    if place > 0 {
        page.append(&lower);
    }
    if !list(state, "schedule").is_empty() {
        let flow = section("Horas de clase, dos semanas", Some(tag("punto: entrega o examen", "faint").upcast()));
        flow.append(&draw::workload(&context.stage, workload(state)));
        page.append(&flow);
    }

    // Lo que falta va junto y en pequeño, no en un hueco por tema.
    let missing: Vec<(&str, &str)> = [
        ("schedule", "Horario", "Escuela › menú … › Pegar horario"),
        ("grades", "Calificaciones", "Escuela › Notas. Con tus rubros, aquí puedes simular la nota final"),
        ("exams", "Exámenes", "Inicio › botón + › Examen"),
    ].into_iter().filter(|(key, ..)| list(state, key).is_empty()).map(|(_, name, how)| (name, how)).collect();
    if !missing.is_empty() {
        let guide = section("Por completar en el iPhone", None);
        let rows = column(0);
        for (name, how) in missing {
            rows.append(&item(GRAY, name, how, None));
        }
        finish(&rows);
        guide.append(&rows);
        page.append(&guide);
    }
    page.upcast()
}

// ── Agenda ─────────────────────────────────────────────────────

/// Con qué se cruza un evento ese mismo día.
fn clash<'a>(all: &'a [Moment], index: usize) -> Option<&'a Moment> {
    let one = &all[index];
    all.iter().enumerate().find(|(other, m)| {
        *other != index && matches!(m.kind, Kind::Class | Kind::Exam | Kind::Event)
            && one.kind == Kind::Event && m.start < one.end && one.start < m.end
    }).map(|(_, m)| m)
}

fn moment_row(moment: &Moment, clash: Option<&Moment>) -> gtk4::Box {
    let line = row_box(14);
    line.append(&bar(moment.color));
    let title = short(&moment.title, "strong");
    title.set_hexpand(true);
    line.append(&title);
    if let Some(other) = clash {
        let warning = tag("Se cruza", "amber");
        warning.set_tooltip_text(Some(&format!("Con {} ({} – {})", other.title, clock_text(other.start), clock_text(other.end))));
        line.append(&warning);
    } else if moment.kind == Kind::Task {
        line.append(&tag("Entrega", "red"));
    }
    let when = tag(&match moment.kind {
        Kind::AllDay => "Todo el día".to_string(),
        Kind::Task => clock_text(moment.start),
        _ => format!("{} – {}", clock_text(moment.start), clock_text(moment.end)),
    }, "num muted");
    when.set_width_chars(13);
    when.set_xalign(1.0);
    line.append(&when);
    line
}

pub fn agenda(_context: &Context, state: &Value) -> gtk4::Widget {
    let page = column(28);
    let today = Local::now().date_naive();
    let all = list(state, "reminders");
    if !all.is_empty() {
        let reminders = section("Recordatorios", None);
        let rows = column(0);
        for reminder in all {
            let due = local_time(text(reminder, "due")).map(|d| d.date());
            let end = due.map(|d| {
                let class = if d < today { "red" } else if d == today { "amber" } else { "muted" };
                tag(&relative_day(d), class)
            });
            rows.append(&item(color_of(text(reminder, "list")), text(reminder, "title"), text(reminder, "list"), end));
        }
        finish(&rows);
        reminders.append(&rows);
        page.append(&reminders);
    }

    let line = section("Próximos días", None);
    let rows = column(0);
    for offset in 0..45 {
        let day = today + Duration::days(offset);
        let found = moments(state, day);
        let visible: Vec<usize> = (0..found.len()).filter(|&i| !matches!(found[i].kind, Kind::Class | Kind::Break)).collect();
        if visible.is_empty() {
            continue;
        }
        let row = row_box(18);
        row.add_css_class("line");
        let date = row_box(9);
        date.set_size_request(92, -1);
        date.set_valign(gtk4::Align::Start);
        let number = tag(&day.day().to_string(), "number");
        number.set_width_chars(2);
        date.append(&number);
        let words = column(0);
        words.set_valign(gtk4::Align::Center);
        words.append(&tag(&if offset == 0 { "hoy".to_string() } else { short_day(day) }, if offset == 0 { "accent" } else { "" }));
        words.append(&tag(&MONTHS[day.month0() as usize].chars().take(3).collect::<String>(), "faint"));
        date.append(&words);
        row.append(&date);
        let events = column(10);
        events.set_hexpand(true);
        events.set_valign(gtk4::Align::Center);
        for index in visible {
            events.append(&moment_row(&found[index], clash(&found, index)));
        }
        row.append(&events);
        rows.append(&row);
    }
    finish(&rows);
    if rows.first_child().is_none() {
        rows.append(&label("Sin eventos. Da permiso de calendario en el iPhone.", "muted"));
    }
    line.append(&rows);
    page.append(&line);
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

fn drop_zone(context: &Context, compact: bool) -> gtk4::Box {
    let store = &context.store;
    let drop = column(0);
    drop.add_css_class("drop");
    let inside = column(12);
    let title = label("Suelta archivos aquí", "muted");
    title.set_xalign(0.5);
    title.set_justify(gtk4::Justification::Center);
    inside.append(&title);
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
    inside.append(&choose);
    let waiting = store.listing("para-iphone");
    if compact && !waiting.is_empty() {
        let note = label(&format!("{} por recoger en el iPhone", plural(waiting.len(), "archivo", "archivos")), "faint");
        note.set_xalign(0.5);
        inside.append(&note);
    }
    drop.append(&inside);
    let target = gtk4::DropTarget::new(gdk::FileList::static_type(), gdk::DragAction::COPY);
    let shared = store.clone();
    target.connect_drop(move |_, value, _, _| {
        let Ok(files) = value.get::<gdk::FileList>() else { return false };
        send(&shared, files.files().iter().filter_map(|f| f.path()).collect());
        true
    });
    drop.add_controller(target);
    drop
}

fn file_rows(files: &[store::Entry], color: &str) -> gtk4::Box {
    let rows = column(0);
    for file in files.iter().take(20) {
        rows.append(&item(color, &file.name, "", Some(tag(&size_text(file.size), "num muted"))));
    }
    finish(&rows);
    rows
}

pub fn files(context: &Context, _state: &Value) -> gtk4::Widget {
    let page = column(32);
    let store = &context.store;
    let send = section("Enviar al iPhone", None);
    send.append(&drop_zone(context, false));
    let waiting = store.listing("para-iphone");
    if !waiting.is_empty() {
        send.append(&label("Listos para recoger en el iPhone", "muted"));
        send.append(&file_rows(&waiting, ACCENT));
    }
    page.append(&send);

    // Solo se abre la carpeta: abrir un archivo recibido podría ejecutarlo.
    let folder = |kind: &str| {
        let path = store.root.join(kind);
        Some(link("Abrir carpeta", move || open_path(&path)).upcast())
    };
    let photos = store.listing("fotos");
    let gallery = section("Fotos recibidas", folder("fotos"));
    if photos.is_empty() {
        gallery.append(&label("Mándalas desde el iPhone, en Compartir.", "muted"));
    } else {
        gallery.append(&photo_grid(&photos));
    }
    page.append(&gallery);

    let received = store.listing("archivos");
    let inbox = section("Archivos recibidos", folder("archivos"));
    if received.is_empty() {
        inbox.append(&label("Nada todavía.", "muted"));
    } else {
        inbox.append(&file_rows(&received, GREEN));
    }
    page.append(&inbox);
    page.upcast()
}

fn photo_grid(photos: &[store::Entry]) -> gtk4::FlowBox {
    let flow = gtk4::FlowBox::builder().selection_mode(gtk4::SelectionMode::None)
        .max_children_per_line(8).min_children_per_line(3).column_spacing(8).row_spacing(8).homogeneous(true).build();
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
        button.add_css_class("thumb");
        let path = photo.path.clone();
        button.connect_clicked(move |_| open_path(&path));
        flow.insert(&button, -1);
    }
    flow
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

/// Contenido del menú del iPhone en la barra lateral.
pub fn pair(store: &Store) -> gtk4::Widget {
    let page = column(10);
    let address = format!("{}:{PORT}", store::lan_address());
    page.append(&label("Vincular el iPhone", "section"));
    if let Some(texture) = qr_texture(&format!("uranio://pair?host={address}&code={}", store.code)) {
        let picture = gtk4::Picture::for_paintable(&texture);
        picture.set_size_request(230, 230);
        picture.set_halign(gtk4::Align::Center);
        picture.set_overflow(gtk4::Overflow::Hidden);
        picture.add_css_class("thumb");
        page.append(&picture);
    }
    let how = label("En la misma Wi-Fi: Uranio › Compartir › Tu PC › Escanear QR. Contiene tu código: no lo compartas.", "muted");
    how.set_max_width_chars(34);
    page.append(&how);
    for (name, value) in [("Dirección", address.as_str()), ("Código", store.code.as_str())] {
        let line = row_box(8);
        line.append(&tag(name, "muted"));
        let value = tag(value, "strong");
        value.set_selectable(true);
        line.append(&value);
        page.append(&line);
    }
    page.upcast()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn old_tasks_leave_the_urgent_group() {
        let now = NaiveDateTime::parse_from_str("2030-03-10T12:00:00", "%Y-%m-%dT%H:%M:%S").unwrap();
        let after = |hours: i64| urgency(Some(now + Duration::hours(hours)), now);
        assert_eq!(after(-24 * 8), Urgency::Stale);
        assert_eq!(after(-24), Urgency::Now);
        assert_eq!(after(24), Urgency::Now);
        assert_eq!(after(24 * 5), Urgency::Week);
        assert_eq!(after(24 * 9), Urgency::Later);
        assert_eq!(urgency(None, now), Urgency::Undated);
    }

    #[test]
    fn simulator_projects_the_final_grade() {
        // 80 en un rubro de 40 %; con 63.33 en el 60 % restante se llega a 70.
        assert!((projected(3200.0, 60.0, 190.0 / 3.0) - 70.0).abs() < 1e-9);
    }
}

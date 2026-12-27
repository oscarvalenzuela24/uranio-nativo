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

const PETA: &str = "#4ade80";

fn event_color(event: &Value) -> &'static str {
    match text(event, "calendar") {
        store::PETA => PETA,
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
                            detail: String::new(), color: "#ffb340", kind: Kind::Exam });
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
                color: if rest { "#6b7089" } else { color_of(text(block, "subject")) },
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
                                detail: "Entrega".into(), color: "#ff5c85", kind: Kind::Task });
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

// ── Inicio ─────────────────────────────────────────────────────

fn hero(context: &Context, state: &Value) -> gtk4::Box {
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
        timed(day).into_iter().find(|m| m.kind != Kind::Break).map(|m| (offset, day, m))
    });

    let (fraction, color, big, small, over, title, under) = if let Some(m) = current {
        let after = next.map_or_else(|| format!("Hasta las {}", clock_text(m.end)),
                                     |n| format!("Sigue {} a las {}", n.title, clock_text(n.start)));
        let under = if m.kind == Kind::Class && !m.detail.is_empty() { format!("{} · {after}", m.detail) } else { after };
        ((minute - m.start) as f64 / (m.end - m.start).max(1) as f64, m.color, (m.end - minute).to_string(),
         "minutos".to_string(), "AHORA", m.title.clone(), under)
    } else if let Some(m) = next {
        let wait = m.start - minute;
        let (big, small) = if wait < 100 { (wait.to_string(), "en min") } else { (format!("{}h", wait / 60), "faltan") };
        (0.0, m.color, big, small.into(), "LO SIGUIENTE", m.title.clone(),
         format!("Hoy a las {} {}", clock_text(m.start), m.detail))
    } else if let Some((offset, day, m)) = &coming {
        (0.0, m.color, offset.to_string(), if *offset == 1 { "día".into() } else { "días".into() }, "LO SIGUIENTE",
         m.title.clone(), format!("{} a las {}", if *offset == 1 { "Mañana".into() } else { date_name(*day) }, clock_text(m.start)))
    } else {
        (1.0, "#4ade80", "✓".into(), "libre".into(), "HOY", "Nada en la agenda".into(),
         "Buen momento para adelantar tareas".into())
    };

    let card = card("", "");
    let line = row_box(20);
    line.set_vexpand(true);
    line.append(&draw::ring(&context.stage, 124, fraction, color, big, small));
    let words = column(4);
    words.set_valign(gtk4::Align::Center);
    words.set_hexpand(true);
    words.append(&colored(over, color, "over"));
    words.append(&label(&title, "hero"));
    words.append(&label(&under, "muted"));
    line.append(&words);
    card.append(&line);
    card
}

/// Una celda de la tira de estado: punto de color, nombre y dato.
fn sensor(context: &Context, name: &str, value: &str, color: &str, page: usize) -> gtk4::Button {
    let inner = column(1);
    let head = row_box(6);
    head.append(&colored("●", color, "dot"));
    head.append(&tag(name, "over-soft"));
    inner.append(&head);
    let value = tag(value, "strong");
    value.set_ellipsize(gtk4::pango::EllipsizeMode::End);
    inner.append(&value);
    let button = gtk4::Button::builder().child(&inner).hexpand(true).build();
    button.add_css_class("sensor");
    let go = context.go.clone();
    button.connect_clicked(move |_| go(page));
    button
}

fn sensors(context: &Context, state: &Value) -> gtk4::Box {
    let now = Local::now();
    let strip = card("", "");
    strip.add_css_class("slim");
    let line = row_box(6);
    line.set_homogeneous(true);

    let (value, color) = match state.get("syncedAt").and_then(Value::as_i64).map(|t| (now.timestamp() - t).max(0) / 60) {
        None => ("Sin vincular".to_string(), "#8b8fa8"),
        Some(0) => ("Recién sincronizado".into(), "#4ade80"),
        Some(m) if m < 60 => (format!("Hace {m} min"), "#4ade80"),
        Some(m) if m < 24 * 60 => (format!("Hace {} h", m / 60), "#4ade80"),
        Some(m) => (format!("Hace {}", plural((m / 1440) as usize, "día", "días")), "#ffb340"),
    };
    line.append(&sensor(context, "iPhone", &value, color, 4));

    let (soon, open) = (tasks_in(state, Urgency::Now).len(), pending(state).len());
    let (value, color) = if soon > 0 { (plural(soon, "urgente", "urgentes"), "#ff5c85") }
        else if open > 0 { (plural(open, "pendiente", "pendientes"), "#4aa3ff") }
        else { ("Al día".to_string(), "#4ade80") };
    line.append(&sensor(context, "Tareas", &value, color, 1));

    let workout = store::events(state).into_iter()
        .find(|(_, end, e)| text(e, "calendar") == store::PETA && *end > now.naive_local());
    if let Some((start, _, event)) = workout {
        let title = text(event, "title").trim_start_matches("Peta: ");
        let value = format!("{title}, {} {}", relative_day(start.date()), start.format("%H:%M"));
        line.append(&sensor(context, "Peta", &value, PETA, 3));
    }

    if let Some(exam) = exams(state).first() {
        let value = match days_left(text(exam, "date")).unwrap_or(0) {
            0 => "Examen hoy".to_string(),
            1 => "Examen mañana".into(),
            days => format!("Examen en {days} días"),
        };
        line.append(&sensor(context, "Escuela", &value, "#ffb340", 2));
    } else if !list(state, "schedule").is_empty() {
        line.append(&sensor(context, "Escuela", "Sin exámenes", "#4ade80", 2));
    }
    strip.append(&line);
    strip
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

/// Solo las cifras que existen: sin datos no hay tarjeta.
fn stats(context: &Context, state: &Value) -> Option<gtk4::Box> {
    let line = row_box(16);
    line.set_homogeneous(true);
    let grades: Vec<f64> = list(state, "grades").iter().filter_map(|g| number(g, "average")).collect();
    if !grades.is_empty() {
        let average = grades.iter().sum::<f64>() / grades.len() as f64;
        line.append(&stat(context, &format!("{average:.1}"), "promedio", "#4ade80", 2));
    }
    let absences = list(state, "absences");
    if !absences.is_empty() {
        let missed = absences.iter().filter_map(|a| number(a, "count")).fold(0.0, |a, b| a + b);
        line.append(&stat(context, &missed.to_string(), "faltas", "#ffb340", 2));
    }
    if let Some((exam, days)) = exams(state).first().and_then(|x| Some((*x, days_left(text(x, "date"))?))) {
        let unit = if days == 1 { "día" } else { "días" };
        line.append(&stat(context, &days.to_string(), &format!("{unit} para {}", text(exam, "subject")), "#ff5c85", 2));
    }
    line.first_child().map(|_| line)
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
    let card = card("Tu semana", "");
    let days = row_box(6);
    days.set_homogeneous(true);
    let today = Local::now().date_naive();
    for offset in 0..7 {
        let day = today + Duration::days(offset);
        let cell = column(5);
        let head = row_box(5);
        head.append(&tag(&short_day(day), "muted"));
        head.append(&tag(&day.day().to_string(), "strong"));
        cell.append(&head);

        let all = moments(state, day);
        let lessons = all.iter().filter(|m| m.kind == Kind::Class).count();
        let rest: Vec<&Moment> = all.iter().filter(|m| !matches!(m.kind, Kind::Class | Kind::Break)).collect();
        if lessons > 0 {
            cell.append(&tag(&plural(lessons, "clase", "clases"), "muted"));
        }
        for moment in rest.iter().take(3) {
            let entry = colored(moment.title.trim_start_matches("Peta: "), moment.color, "entry");
            entry.set_ellipsize(gtk4::pango::EllipsizeMode::End);
            let when = if moment.kind == Kind::AllDay { "Todo el día".to_string() } else { clock_text(moment.start) };
            entry.set_tooltip_text(Some(&format!("{}\n{when}", moment.title)));
            cell.append(&entry);
        }
        if rest.len() > 3 {
            cell.append(&tag(&format!("+{}", rest.len() - 3), "muted"));
        }
        if all.is_empty() {
            cell.append(&tag("libre", "faint"));
        }
        let button = gtk4::Button::builder().child(&cell).build();
        button.add_css_class("day");
        if offset == 0 {
            button.add_css_class("today");
        }
        let go = context.go.clone();
        button.connect_clicked(move |_| go(3));
        days.append(&button);
    }
    card.append(&days);
    card
}

pub fn home(context: &Context, state: &Value) -> gtk4::Widget {
    let page = column(16);
    page.append(&sensors(context, state));

    let top = grid();
    top.attach(&hero(context, state), 0, 0, 7, 1);
    let urgent = tasks_in(state, Urgency::Now);
    let stale = tasks_in(state, Urgency::Stale).len();
    let box_urgent = card("Urgente", "");
    for task in urgent.iter().take(3) {
        box_urgent.append(&task_item(task));
    }
    empty(&box_urgent, urgent.is_empty(), "Nada vence en las próximas 48 horas.");
    let go = context.go.clone();
    if urgent.len() > 3 {
        let go = go.clone();
        box_urgent.append(&chip(&format!("Ver {} más", urgent.len() - 3), "chip", move || go(1)));
    }
    if stale > 0 {
        box_urgent.append(&chip(&plural(stale, "atrasada de antes", "atrasadas de antes"), "chip", move || go(1)));
    }
    top.attach(&box_urgent, 7, 0, 6, 1);
    page.append(&top);

    let now = Local::now().naive_local();
    let slots: Vec<Slot> = moments(state, now.date())
        .into_iter()
        .filter(|m| !matches!(m.kind, Kind::AllDay | Kind::Task))
        .map(|m| Slot {
            start: m.start as f64,
            end: m.end as f64,
            detail: format!("{} – {} {}", clock_text(m.start), clock_text(m.end), m.detail),
            name: m.title,
            color: m.color,
        })
        .collect();
    if !slots.is_empty() {
        let today = card("Tu día", "");
        today.append(&draw::timeline(&context.stage, slots, f64::from(now.hour() * 60 + now.minute())));
        page.append(&today);
    }
    page.append(&week(context, state));
    if let Some(stats) = stats(context, state) {
        page.append(&stats);
    }
    if !list(state, "schedule").is_empty() {
        let flow = card("Carga de dos semanas", "● entregas y exámenes");
        flow.append(&draw::workload(&context.stage, workload(state)));
        page.append(&flow);
    }

    let lower = grid();
    let mut later = tasks_in(state, Urgency::Week);
    later.extend(tasks_in(state, Urgency::Later));
    later.extend(tasks_in(state, Urgency::Undated));
    let share = drop_zone(context, true);
    if later.is_empty() {
        lower.attach(&share, 0, 0, 13, 1);
    } else {
        let recent = card("Más adelante", &later.len().to_string());
        for task in later.iter().take(4) {
            recent.append(&task_item(task));
        }
        lower.attach(&recent, 0, 0, 8, 1);
        lower.attach(&share, 8, 0, 5, 1);
    }
    page.append(&lower);

    let links = row_box(8);
    links.set_halign(gtk4::Align::Center);
    for (name, uri) in [("WhatsApp", "https://web.whatsapp.com"), ("Instagram", "https://www.instagram.com"),
                        ("Classroom", "https://classroom.google.com"), ("iCloud", "https://www.icloud.com")] {
        links.append(&chip(&format!("{name} ↗"), "chip", move || open_uri(uri)));
    }
    page.append(&links);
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
        let none = card("", "");
        none.add_css_class("slim");
        none.append(&label("Nada por aquí.", "muted"));
        into.append(&none);
        return;
    }
    if filter != 0 {
        let all = card("", "");
        for task in shown.iter().take(60) {
            all.append(&task_item(task));
        }
        into.append(&all);
        return;
    }
    for (group, name) in GROUPS {
        let members: Vec<&&Value> = shown.iter().filter(|t| urgency(due(t), now) == group).collect();
        if members.is_empty() {
            continue;
        }
        let rows = column(12);
        for task in members.iter().take(60) {
            rows.append(&task_item(task));
        }
        if group == Urgency::Stale {
            // Lo de otro corte no estorba, pero sigue a un clic.
            let section = card("", "");
            section.add_css_class("slim");
            section.append(&gtk4::Expander::builder().label(format!("{name} · {}", members.len()))
                .child(&rows).expanded(!query.is_empty()).build());
            into.append(&section);
        } else {
            let section = card(name, &members.len().to_string());
            section.append(&rows);
            into.append(&section);
        }
    }
}

pub fn tasks(context: &Context, state: &Value) -> gtk4::Widget {
    let page = column(16);
    let bar = card("", "");
    bar.add_css_class("slim");
    let line = row_box(8);
    let items = column(16);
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
    page.append(&items);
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

    if !list(state, "schedule").is_empty() {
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
        page.append(&week);
    }

    let with_grades = list(state, "grades");
    if !with_grades.is_empty() {
        let courses = grid();
        for (index, course) in with_grades.iter().enumerate() {
            courses.attach(&course_card(context, course), (index % 2) as i32, (index / 2) as i32, 1, 1);
        }
        page.append(&courses);
    }

    let lower = row_box(16);
    lower.set_homogeneous(true);
    if !exams(state).is_empty() {
        let next = card("Exámenes", "próximos");
        for exam in exams(state) {
            let left = days_left(text(exam, "date")).unwrap_or(0);
            let date = NaiveDate::parse_from_str(text(exam, "date"), "%Y-%m-%d").map(date_name).unwrap_or_default();
            let note = match left { 0 => "Hoy".to_string(), 1 => "Mañana".into(), n => format!("en {n} días") };
            next.append(&item(&initial(text(exam, "subject")), "#ffb340", text(exam, "subject"),
                              &format!("{date} · {}", text(exam, "time")), Some(tag(&note, "pill amber"))));
        }
        lower.append(&next);
    }
    let mut absences: Vec<&Value> = list(state, "absences").iter().collect();
    absences.sort_by(|a, b| number(b, "count").unwrap_or(0.0).total_cmp(&number(a, "count").unwrap_or(0.0)));
    if !absences.is_empty() {
        let missed = card("Asistencia", "faltas");
        for absence in absences {
            missed.append(&absence_item(absence));
        }
        lower.append(&missed);
    }
    if lower.first_child().is_some() {
        page.append(&lower);
    }

    // Lo que falta va junto y en pequeño, no en una tarjeta vacía por tema.
    let missing: Vec<(&str, &str)> = [
        ("schedule", "Horario", "Escuela › Horario › Pegar horario"),
        ("grades", "Calificaciones", "Escuela › Notas: agrega rubros y aquí simulas tu nota"),
        ("exams", "Exámenes", "botón + › Examen"),
    ].into_iter().filter(|(key, ..)| list(state, key).is_empty()).map(|(_, name, how)| (name, how)).collect();
    if !missing.is_empty() {
        let guide = card("Por completar en el iPhone", "");
        for (name, how) in missing {
            let line = row_box(12);
            let name = tag(name, "strong");
            name.set_width_chars(14);
            line.append(&name);
            line.append(&label(how, "muted"));
            guide.append(&line);
        }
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
    let line = row_box(12);
    let when = match moment.kind {
        Kind::AllDay => "Todo el día".to_string(),
        Kind::Task => clock_text(moment.start),
        _ => format!("{} – {}", clock_text(moment.start), clock_text(moment.end)),
    };
    let when = tag(&when, "muted");
    when.set_width_chars(13);
    line.append(&when);
    line.append(&colored("●", moment.color, "dot"));
    let title = label(&moment.title, "strong");
    title.set_hexpand(true);
    line.append(&title);
    if let Some(other) = clash {
        let warning = tag("Se cruza", "pill amber");
        warning.set_tooltip_text(Some(&format!("Con {} ({} – {})", other.title, clock_text(other.start), clock_text(other.end))));
        line.append(&warning);
    } else if moment.kind == Kind::Task {
        line.append(&tag("Entrega", "pill red"));
    }
    line
}

pub fn agenda(_context: &Context, state: &Value) -> gtk4::Widget {
    let page = column(16);
    let today = Local::now().date_naive();
    let all = list(state, "reminders");
    if !all.is_empty() {
        let reminders = card("Recordatorios", &all.len().to_string());
        for reminder in all {
            let due = local_time(text(reminder, "due")).map(|d| d.date());
            let detail = due.map_or_else(|| text(reminder, "list").to_string(),
                                         |d| format!("{} · {}", text(reminder, "list"), relative_day(d)));
            let late = due.filter(|d| *d < today).map(|_| tag("Atrasado", "pill red"));
            reminders.append(&item("○", color_of(text(reminder, "list")), text(reminder, "title"), &detail, late));
        }
        page.append(&reminders);
    }

    let line = card("Próximos días", "");
    let mut any = false;
    for offset in 0..45 {
        let day = today + Duration::days(offset);
        let found = moments(state, day);
        let visible: Vec<usize> = (0..found.len()).filter(|&i| !matches!(found[i].kind, Kind::Class | Kind::Break)).collect();
        if visible.is_empty() {
            continue;
        }
        any = true;
        let row = row_box(14);
        row.add_css_class("agenda-day");
        let date = column(0);
        date.set_size_request(74, -1);
        date.append(&label(&match offset { 0 => "Hoy".to_string(), 1 => "Mañana".into(), _ => short_day(day) },
                           if offset < 2 { "strong" } else { "muted" }));
        date.append(&label(&day.day().to_string(), "daynum"));
        if day.day() == 1 || offset == 0 {
            date.append(&label(MONTHS[day.month0() as usize], "muted"));
        }
        row.append(&date);
        let events = column(8);
        events.set_hexpand(true);
        events.set_valign(gtk4::Align::Center);
        for index in visible {
            events.append(&moment_row(&found[index], clash(&found, index)));
        }
        row.append(&events);
        line.append(&row);
    }
    empty(&line, !any, "Sin eventos. Da permiso de calendario en el iPhone.");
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
    let drop = card("", "");
    drop.add_css_class("drop");
    let inside = column(10);
    inside.set_valign(gtk4::Align::Center);
    inside.set_vexpand(compact);
    let title = label("Suelta archivos para el iPhone", "heading");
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
    if compact {
        if !waiting.is_empty() {
            let note = label(&format!("{} por recoger en el iPhone", plural(waiting.len(), "archivo", "archivos")), "muted");
            note.set_xalign(0.5);
            inside.append(&note);
        }
    } else {
        for file in waiting.iter().take(8) {
            inside.append(&item("↑", "#4aa3ff", &file.name, &size_text(file.size), Some(tag("en la bandeja", "pill"))));
        }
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

pub fn files(context: &Context, _state: &Value) -> gtk4::Widget {
    let page = column(16);
    let store = &context.store;
    page.append(&drop_zone(context, false));

    let (photos, received) = (store.listing("fotos"), store.listing("archivos"));
    let inbox = card("Recibido del iPhone", "");
    empty(&inbox, photos.is_empty() && received.is_empty(), "Nada todavía. En el iPhone: Compartir › Enviar.");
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
    if !photos.is_empty() {
        inbox.append(&flow);
    }
    for file in received.iter().take(20) {
        inbox.append(&item("↓", "#4ade80", &file.name, &size_text(file.size), None));
    }
    // Solo se abre la carpeta: abrir un archivo recibido podría ejecutarlo.
    let folders = row_box(8);
    for (name, kind) in [("Carpeta de fotos", "fotos"), ("Carpeta de archivos", "archivos")] {
        let path = store.root.join(kind);
        folders.append(&chip(name, "chip", move || open_path(&path)));
    }
    inbox.append(&folders);
    page.append(&inbox);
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

/// Contenido del menú del iPhone en la cabecera.
pub fn pair(store: &Store) -> gtk4::Widget {
    let page = column(10);
    let address = format!("{}:{PORT}", store::lan_address());
    page.append(&label("Vincular el iPhone", "heading"));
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

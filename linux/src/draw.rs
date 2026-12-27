//! Dibujos animados e interactivos: anillo, gráfica de carga y línea del día.

use std::cell::{Cell, RefCell};
use std::f64::consts::PI;
use std::rc::Rc;

use gtk4::cairo;
use gtk4::prelude::*;

/// Lo que comparte una página mientras entra: avance 0..1 y qué hay que repintar.
#[derive(Default, Clone)]
pub struct Stage {
    pub progress: Rc<Cell<f64>>,
    pub areas: Rc<RefCell<Vec<gtk4::DrawingArea>>>,
}

impl Stage {
    fn area(&self, width: i32, height: i32) -> gtk4::DrawingArea {
        let area = gtk4::DrawingArea::builder().content_width(width).content_height(height).build();
        self.areas.borrow_mut().push(area.clone());
        area
    }
}

pub fn rgb(hex: &str) -> (f64, f64, f64) {
    let value = u32::from_str_radix(hex.trim_start_matches('#'), 16).unwrap_or(0xffffff);
    let part = |shift: u32| f64::from((value >> shift) & 255) / 255.0;
    (part(16), part(8), part(0))
}

fn source(cr: &cairo::Context, color: &str, alpha: f64) {
    let (r, g, b) = rgb(color);
    cr.set_source_rgba(r, g, b, alpha);
}

fn write(cr: &cairo::Context, text: &str, x: f64, y: f64, size: f64, bold: bool, alpha: f64) {
    let weight = if bold { cairo::FontWeight::Bold } else { cairo::FontWeight::Normal };
    cr.select_font_face("SF Pro Display", cairo::FontSlant::Normal, weight);
    cr.set_font_size(size);
    cr.set_source_rgba(1.0, 1.0, 1.0, alpha);
    cr.move_to(x, y);
    let _ = cr.show_text(text);
}

fn centered(cr: &cairo::Context, text: &str, x: f64, y: f64, size: f64, bold: bool, alpha: f64) {
    cr.select_font_face("SF Pro Display", cairo::FontSlant::Normal,
                        if bold { cairo::FontWeight::Bold } else { cairo::FontWeight::Normal });
    cr.set_font_size(size);
    let width = cr.text_extents(text).map_or(0.0, |e| e.x_advance());
    write(cr, text, x - width / 2.0, y, size, bold, alpha);
}

fn rounded(cr: &cairo::Context, x: f64, y: f64, w: f64, h: f64, r: f64) {
    let r = r.min(w / 2.0).min(h / 2.0).max(0.0);
    cr.new_sub_path();
    cr.arc(x + w - r, y + r, r, -PI / 2.0, 0.0);
    cr.arc(x + w - r, y + h - r, r, 0.0, PI / 2.0);
    cr.arc(x + r, y + h - r, r, PI / 2.0, PI);
    cr.arc(x + r, y + r, r, PI, PI * 1.5);
    cr.close_path();
}

/// Anillo con brillo que se llena al entrar.
pub fn ring(stage: &Stage, size: i32, fraction: f64, color: &'static str, big: String, small: String) -> gtk4::DrawingArea {
    let area = stage.area(size, size);
    area.set_halign(gtk4::Align::Center);
    area.set_valign(gtk4::Align::Center);
    let progress = stage.progress.clone();
    area.set_draw_func(move |_, cr, width, height| {
        let (cx, cy) = (f64::from(width) / 2.0, f64::from(height) / 2.0);
        let side = f64::from(width.min(height));
        let thick = side * 0.09;
        let radius = side / 2.0 - thick;
        cr.set_line_cap(cairo::LineCap::Round);
        cr.set_line_width(thick);
        cr.set_source_rgba(1.0, 1.0, 1.0, 0.10);
        cr.arc(cx, cy, radius, 0.0, PI * 2.0);
        let _ = cr.stroke();
        let end = -PI / 2.0 + PI * 2.0 * fraction.clamp(0.001, 1.0) * progress.get();
        for (extra, alpha) in [(thick * 1.6, 0.10), (thick * 0.7, 0.20), (0.0, 1.0)] {
            cr.set_line_width(thick + extra);
            source(cr, color, alpha);
            cr.arc(cx, cy, radius, -PI / 2.0, end);
            let _ = cr.stroke();
        }
        let offset = if small.is_empty() { side * 0.09 } else { 0.0 };
        centered(cr, &big, cx, cy + offset + side * 0.02, side * 0.24, true, 1.0);
        centered(cr, &small, cx, cy + side * 0.17, side * 0.095, false, 0.62);
    });
    area
}

/// Un día de la gráfica.
pub struct Day {
    pub short: String,
    pub long: String,
    pub hours: f64,
    pub due: Vec<String>,
}

/// Curva suave de horas de clase y puntos de entregas; al pasar el ratón, el detalle.
pub fn workload(stage: &Stage, days: Vec<Day>) -> gtk4::DrawingArea {
    let area = stage.area(200, 190);
    area.set_hexpand(true);
    let hover: Rc<Cell<Option<usize>>> = Rc::default();
    let count = days.len().max(2);
    let motion = gtk4::EventControllerMotion::new();
    let (current, target) = (hover.clone(), area.clone());
    motion.connect_motion(move |_, x, _| {
        let step = f64::from(target.width() - 24) / (count - 1) as f64;
        let index = ((x - 12.0) / step).round().clamp(0.0, (count - 1) as f64) as usize;
        if current.replace(Some(index)) != Some(index) {
            target.queue_draw();
        }
    });
    let (current, target) = (hover.clone(), area.clone());
    motion.connect_leave(move |_| {
        current.set(None);
        target.queue_draw();
    });
    area.add_controller(motion);

    let progress = stage.progress.clone();
    area.set_draw_func(move |_, cr, width, height| {
        let (width, height) = (f64::from(width), f64::from(height));
        let base = height - 22.0;
        let top = days.iter().fold(1.0_f64, |a, d| a.max(d.hours)) * 1.25;
        let x = |i: usize| 12.0 + i as f64 * (width - 24.0) / (count - 1) as f64;
        let y = |value: f64| base - value / top * (base - 12.0) * progress.get();
        let curve = || {
            cr.move_to(x(0), y(days[0].hours));
            for i in 1..days.len() {
                let middle = (x(i - 1) + x(i)) / 2.0;
                cr.curve_to(middle, y(days[i - 1].hours), middle, y(days[i].hours), x(i), y(days[i].hours));
            }
        };
        if days.is_empty() {
            return;
        }
        curve();
        cr.line_to(x(days.len() - 1), base);
        cr.line_to(x(0), base);
        cr.close_path();
        let fill = cairo::LinearGradient::new(0.0, 0.0, 0.0, base);
        fill.add_color_stop_rgba(0.0, 0.35, 0.65, 1.0, 0.45);
        fill.add_color_stop_rgba(1.0, 0.35, 0.65, 1.0, 0.0);
        let _ = cr.set_source(&fill);
        let _ = cr.fill();
        for (line, alpha) in [(9.0, 0.14), (3.0, 1.0)] {
            curve();
            cr.set_line_width(line);
            source(cr, "#6fb4ff", alpha);
            let _ = cr.stroke();
        }
        for (i, day) in days.iter().enumerate() {
            if !day.due.is_empty() {
                source(cr, "#ffb340", 1.0);
                cr.arc(x(i), y(day.hours), 4.5 + day.due.len().min(3) as f64, 0.0, PI * 2.0);
                let _ = cr.fill();
            }
            if i % 2 == 0 {
                centered(cr, &day.short, x(i).clamp(20.0, width - 20.0), height - 4.0, 10.5, false, 0.55);
            }
        }
        let Some(index) = hover.get().filter(|&i| i < days.len()) else { return };
        let day = &days[index];
        cr.set_line_width(1.0);
        cr.set_source_rgba(1.0, 1.0, 1.0, 0.35);
        cr.move_to(x(index), 0.0);
        cr.line_to(x(index), base);
        let _ = cr.stroke();
        cr.set_source_rgba(1.0, 1.0, 1.0, 1.0);
        cr.arc(x(index), y(day.hours), 5.5, 0.0, PI * 2.0);
        let _ = cr.fill();
        let mut lines = vec![day.long.clone(), format!("{:.1} h de clase", day.hours)];
        lines.extend(day.due.iter().take(3).cloned());
        let (box_width, box_height) = (210.0, 14.0 + lines.len() as f64 * 17.0);
        let left = if x(index) + box_width + 14.0 < width { x(index) + 12.0 } else { x(index) - box_width - 12.0 };
        rounded(cr, left, 4.0, box_width, box_height, 12.0);
        cr.set_source_rgba(0.06, 0.07, 0.12, 0.92);
        let _ = cr.fill_preserve();
        cr.set_source_rgba(1.0, 1.0, 1.0, 0.25);
        let _ = cr.stroke();
        for (row, text) in lines.iter().enumerate() {
            let short: String = text.chars().take(32).collect();
            write(cr, &short, left + 11.0, 23.0 + row as f64 * 17.0, 11.5, row == 0, if row == 0 { 1.0 } else { 0.78 });
        }
    });
    area
}

/// Un bloque del día, en minutos.
pub struct Slot {
    pub start: f64,
    pub end: f64,
    pub name: String,
    pub detail: String,
    pub color: &'static str,
}

/// El día en una línea, con la hora actual marcada y detalle al pasar el ratón.
pub fn timeline(stage: &Stage, slots: Vec<Slot>, now: f64) -> gtk4::DrawingArea {
    let area = stage.area(200, 74);
    area.set_hexpand(true);
    // Horas enteras, con la actual dentro y al menos ocho, para que un solo bloque no llene la línea.
    let first = (slots.iter().fold(now, |a, s| a.min(s.start)) / 60.0).floor() * 60.0;
    let last = (slots.iter().fold(now, |a, s| a.max(s.end)) / 60.0).ceil() * 60.0;
    let last = last.max(first + 480.0).min(1440.0);
    let first = first.min(last - 480.0);
    let span = (last - first).max(1.0);
    let slots = Rc::new(slots);

    area.set_has_tooltip(true);
    let shared = slots.clone();
    area.connect_query_tooltip(move |area, x, _, _, tooltip| {
        let minute = first + f64::from(x) / f64::from(area.width().max(1)) * span;
        let Some(slot) = shared.iter().find(|s| s.start <= minute && minute < s.end) else { return false };
        tooltip.set_text(Some(&format!("{}\n{}", slot.name, slot.detail)));
        true
    });

    let progress = stage.progress.clone();
    area.set_draw_func(move |_, cr, width, _| {
        let width = f64::from(width);
        let x = |minute: f64| (minute - first) / span * width;
        for (index, slot) in slots.iter().enumerate() {
            // Lo que se cruza se reparte en dos carriles.
            let crosses = |other: &Slot| other.start < slot.end && slot.start < other.end;
            let before = slots[..index].iter().filter(|s| crosses(s)).count();
            let (top, tall) = match (before, slots[index + 1..].iter().any(crosses)) {
                (0, false) => (8.0, 44.0),
                (n, _) => (8.0 + (n % 2) as f64 * 23.0, 21.0),
            };
            let (left, wide) = (x(slot.start) + 2.0, (x(slot.end) - x(slot.start) - 4.0) * progress.get());
            if wide <= 0.0 {
                continue;
            }
            let live = slot.start <= now && now < slot.end;
            rounded(cr, left, top, wide, tall, 12.0);
            source(cr, slot.color, if live { 0.95 } else if slot.end <= now { 0.22 } else { 0.55 });
            let _ = cr.fill();
            if wide > 36.0 {
                let fit = ((wide - 14.0) / 6.8) as usize;
                let short: String = slot.name.chars().take(fit).collect();
                write(cr, &short, left + 8.0, top + tall / 2.0 + 4.0, 11.5, true, 0.96);
            }
        }
        write(cr, &clock(first), 0.0, 70.0, 10.5, false, 0.55);
        centered(cr, &clock(last), width - 16.0, 70.0, 10.5, false, 0.55);
        if now >= first && now <= last {
            cr.set_source_rgba(1.0, 1.0, 1.0, 1.0);
            cr.set_line_width(2.0);
            cr.move_to(x(now), 2.0);
            cr.line_to(x(now), 58.0);
            let _ = cr.stroke();
            cr.arc(x(now), 3.0, 3.5, 0.0, PI * 2.0);
            let _ = cr.fill();
        }
    });
    area
}

fn clock(minute: f64) -> String {
    format!("{}:{:02}", minute as u32 / 60, minute as u32 % 60)
}

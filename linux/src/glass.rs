//! Cristal líquido dibujado por la GPU detrás de los widgets. La ventana es
//! transparente: el desenfoque de lo que hay detrás lo pone el compositor; aquí van
//! el tinte, el canto, la dispersión de color, los brillos que siguen al ratón y la
//! gota que se estira entre pestañas.

use std::ffi::c_void;
use std::sync::Once;

use glow::HasContext;

/// Un panel en píxeles de la ventana: x, y, ancho, alto.
#[derive(Clone, Copy, Default)]
pub struct Pane {
    pub rect: [f32; 4],
    pub radius: f32,
    /// Segundo rectángulo que se funde con el primero (la estela de la gota).
    pub trail: [f32; 4],
    pub clip: Option<[f32; 4]>,
    pub alpha: f32,
    pub accent: bool,
}

pub struct Glass {
    gl: glow::Context,
    program: glow::Program,
    vao: glow::VertexArray,
}

const VERTEX: &str = "
void main() {
    vec2 corner = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);
    gl_Position = vec4(corner * 2.0 - 1.0, 0.0, 1.0);
}";

const FRAGMENT: &str = "
uniform vec2 u_size;
uniform vec4 u_rect;
uniform vec4 u_trail;
uniform float u_radius;
uniform vec2 u_mouse;
uniform float u_density;
uniform float u_alpha;
uniform float u_scale;
uniform float u_accent;
out vec4 color;

float box(vec2 p, vec4 r, float radius) {
    vec2 half_size = r.zw * 0.5;
    radius = min(radius, min(half_size.x, half_size.y));
    vec2 q = abs(p - r.xy - half_size) - half_size + radius;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

float shape(vec2 p) {
    float d = box(p, u_rect, u_radius);
    if (u_trail.z > 0.0) {
        float t = box(p, u_trail, u_radius);
        float k = 22.0 * u_scale;
        float h = clamp(0.5 + 0.5 * (t - d) / k, 0.0, 1.0);
        d = mix(t, d, h) - k * h * (1.0 - h);
    }
    return d;
}

float noise(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }

void main() {
    vec2 p = vec2(gl_FragCoord.x, u_size.y - gl_FragCoord.y);
    float d = shape(p);
    float inside = smoothstep(0.8, -0.8, d);
    float shadow = 0.24 * exp(-max(d, 0.0) / (13.0 * u_scale)) * (1.0 - inside);

    vec2 e = vec2(1.0, 0.0);
    vec2 n = normalize(vec2(shape(p + e.xy) - shape(p - e.xy), shape(p + e.yx) - shape(p - e.yx)) + 1e-5);
    float depth = clamp(-d / (26.0 * u_scale), 0.0, 1.0);
    float bevel = pow(1.0 - depth, 3.0);

    // La luz viene de arriba a la izquierda y se inclina hacia el ratón.
    vec2 centre = u_rect.xy + u_rect.zw * 0.5;
    vec2 to_mouse = (u_mouse - centre) / (700.0 * u_scale);
    vec2 light = normalize(vec2(-0.55, -0.85) + clamp(to_mouse, -1.0, 1.0));
    float facing = dot(n, light);
    float spec = pow(max(facing, 0.0), 3.0) + 0.55 * pow(max(-facing, 0.0), 4.0);

    // Canto: una línea de luz separada en rojo, verde y azul, como una lente.
    float width = 1.3 * u_scale;
    vec3 line = vec3(
        exp(-pow((d + 1.0 * u_scale + 0.6 * u_scale) / width, 2.0)),
        exp(-pow((d + 1.0 * u_scale) / width, 2.0)),
        exp(-pow((d + 1.0 * u_scale - 0.6 * u_scale) / width, 2.0)));

    float height = clamp((p.y - u_rect.y) / max(u_rect.w, 1.0), 0.0, 1.0);
    vec3 tint = mix(vec3(0.56, 0.61, 0.78), vec3(0.34, 0.38, 0.55), height);
    float density = u_density;
    if (u_accent > 0.5) {
        tint = mix(vec3(0.36, 0.62, 1.0), vec3(0.34, 0.30, 0.92), height);
        density = 0.78;
    }

    vec3 rgb = tint * density;
    float a = density;
    float glow = exp(-distance(p, u_mouse) / (190.0 * u_scale)) * inside;
    float sheen = 0.05 * (1.0 - height) * (1.0 - height);
    float add = sheen + 0.10 * glow + bevel * (0.07 + 0.20 * spec);
    rgb = rgb * (1.0 - add) + vec3(add);
    a = a * (1.0 - add) + add;

    vec3 rim = line * (0.12 + (u_accent > 0.5 ? 0.78 : 0.42) * spec + 0.28 * glow);
    rgb = rgb * (1.0 - rim) + rim;
    a = max(a, max(rim.r, max(rim.g, rim.b)));
    rgb += (noise(p) - 0.5) * 0.018 * a;

    rgb *= inside;
    a *= inside;
    a += shadow * (1.0 - a);
    color = vec4(rgb, a) * u_alpha;
}";

/// Las funciones de OpenGL se piden a libepoxy, la misma que usa GTK.
fn load_functions() {
    static ONCE: Once = Once::new();
    ONCE.call_once(|| {
        // SAFETY: libepoxy ya está cargada por GTK y no se descarga nunca.
        let library = unsafe { libloading::os::unix::Library::new("libepoxy.so.0") };
        let Ok(library) = library else { return };
        let library = Box::leak(Box::new(library));
        epoxy::load_with(|name| {
            // SAFETY: solo se lee la dirección del símbolo.
            unsafe { library.get::<*const c_void>(name.as_bytes()) }.map(|symbol| *symbol).unwrap_or(std::ptr::null())
        });
    });
}

impl Glass {
    /// Con el contexto de la `GLArea` activo.
    pub fn new(es: bool) -> Result<Glass, String> {
        load_functions();
        // SAFETY: hay un contexto OpenGL activo y todos los objetos son de este contexto.
        unsafe {
            let gl = glow::Context::from_loader_function(|name| epoxy::get_proc_addr(name));
            let head = if es { "#version 300 es\nprecision highp float;\n" } else { "#version 330 core\n" };
            let program = gl.create_program()?;
            let mut shaders = Vec::new();
            for (kind, source) in [(glow::VERTEX_SHADER, VERTEX), (glow::FRAGMENT_SHADER, FRAGMENT)] {
                let shader = gl.create_shader(kind)?;
                gl.shader_source(shader, &format!("{head}{source}"));
                gl.compile_shader(shader);
                if !gl.get_shader_compile_status(shader) {
                    return Err(gl.get_shader_info_log(shader));
                }
                gl.attach_shader(program, shader);
                shaders.push(shader);
            }
            gl.link_program(program);
            if !gl.get_program_link_status(program) {
                return Err(gl.get_program_info_log(program));
            }
            for shader in shaders {
                gl.delete_shader(shader);
            }
            let vao = gl.create_vertex_array()?;
            Ok(Glass { gl, program, vao })
        }
    }

    pub fn draw(&self, size: (i32, i32), scale: f32, mouse: (f32, f32), density: f32, panes: &[Pane]) {
        let gl = &self.gl;
        let scaled = |r: [f32; 4]| r.map(|v| v * scale);
        // SAFETY: GTK llama a `render` con este contexto activo.
        unsafe {
            gl.disable(glow::SCISSOR_TEST);
            gl.clear_color(0.0, 0.0, 0.0, 0.0);
            gl.clear(glow::COLOR_BUFFER_BIT);
            gl.enable(glow::BLEND);
            gl.blend_func(glow::ONE, glow::ONE_MINUS_SRC_ALPHA);
            gl.enable(glow::SCISSOR_TEST);
            gl.use_program(Some(self.program));
            gl.bind_vertex_array(Some(self.vao));
            let at = |name: &str| gl.get_uniform_location(self.program, name);
            gl.uniform_2_f32(at("u_size").as_ref(), size.0 as f32, size.1 as f32);
            gl.uniform_2_f32(at("u_mouse").as_ref(), mouse.0 * scale, mouse.1 * scale);
            gl.uniform_1_f32(at("u_density").as_ref(), density);
            gl.uniform_1_f32(at("u_scale").as_ref(), scale);
            let [rect_at, trail_at, radius_at, alpha_at, accent_at] =
                ["u_rect", "u_trail", "u_radius", "u_alpha", "u_accent"].map(at);
            for pane in panes {
                let rect = scaled(pane.rect);
                let trail = scaled(pane.trail);
                let margin = 44.0 * scale;
                // Solo se sombrea lo que ocupa el panel y su sombra.
                let mut left = rect[0];
                let mut top = rect[1];
                let mut right = rect[0] + rect[2];
                let mut bottom = rect[1] + rect[3];
                if trail[2] > 0.0 {
                    left = left.min(trail[0]);
                    top = top.min(trail[1]);
                    right = right.max(trail[0] + trail[2]);
                    bottom = bottom.max(trail[1] + trail[3]);
                }
                (left, top, right, bottom) = (left - margin, top - margin, right + margin, bottom + margin);
                if let Some(clip) = pane.clip.map(scaled) {
                    (left, top) = (left.max(clip[0]), top.max(clip[1]));
                    (right, bottom) = (right.min(clip[0] + clip[2]), bottom.min(clip[1] + clip[3]));
                }
                if right <= left || bottom <= top {
                    continue;
                }
                gl.scissor(left as i32, size.1 - bottom as i32, (right - left) as i32, (bottom - top) as i32);
                gl.uniform_4_f32(rect_at.as_ref(), rect[0], rect[1], rect[2], rect[3]);
                gl.uniform_4_f32(trail_at.as_ref(), trail[0], trail[1], trail[2], trail[3]);
                gl.uniform_1_f32(radius_at.as_ref(), pane.radius * scale);
                gl.uniform_1_f32(alpha_at.as_ref(), pane.alpha);
                gl.uniform_1_f32(accent_at.as_ref(), if pane.accent { 1.0 } else { 0.0 });
                gl.draw_arrays(glow::TRIANGLES, 0, 3);
            }
            gl.disable(glow::SCISSOR_TEST);
            gl.bind_vertex_array(None);
            gl.use_program(None);
        }
    }
}

// One full-screen triangle. The only binding is a 64-byte uniform buffer.
struct Settings {
  viewport: vec2f,     // 1000 × 520 pixels
  stage: f32,          // 0 pin, 1 sticker, 2 paint, 3 layers
  angle: f32,          // radians, clockwise in Y-down coordinates
  pixelsPerUnit: f32,
  radius: f32,         // hole radius in local units
  width: f32,          // full stroke width in local units
  view: f32,           // Paint: 0 painted, 1 fill mask, 2 stroke mask
                       // Layers: 0 behind the tag, 1 printed on it
  opacity: f32,        // 0 to 1
  slide: f32,          // mask translation in world units
  each: f32,           // 1 fades each hill individually
  blueOnTop: f32,      // 1 brings the blue hill to the front
  stickerAngle: f32,   // radians relative to the tag
  mixAmount: f32,      // Squircle: 0 square, 1 circle
  corner: f32,         // Squircle: corner radius of the rounded rectangle
}
@group(0) @binding(0) var<uniform> u: Settings;

@vertex fn vertex(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
  let vertices = array(vec2f(-1, -1), vec2f(3, -1), vec2f(-1, 3));
  return vec4f(vertices[i], 0, 1);
}

// 1. Place a point with fwd and sample a shape with inv.
struct Transform {
  fwd: mat3x3f,
  inv: mat3x3f,
}

fn pose(t: vec2f, angle: f32) -> Transform {
  let c = cos(angle);
  let s = sin(angle);
  let r = mat2x2f(vec2f(c, s), vec2f(-s, c));
  let back = transpose(r); // pure rotation
  return Transform(
    mat3x3f(vec3f(r[0], 0), vec3f(r[1], 0), vec3f(t, 1)),
    mat3x3f(vec3f(back[0], 0), vec3f(back[1], 0), vec3f(-(back * t), 1))
  );
}

fn compose(parent: Transform, child: Transform) -> Transform {
  return Transform(parent.fwd * child.fwd, child.inv * parent.inv);
}

// 2. Measure in the shape's own coordinates.
fn roundBox(p: vec2f, halfSize: vec2f, r: f32) -> f32 {
  let q = abs(p) - halfSize + vec2f(r);
  return length(max(q, vec2f(0))) + min(max(q.x, q.y), 0.0) - r;
}

fn coverage(d: f32) -> f32 {
  let aa = max(0.5 * fwidth(d), 0.00001);
  return 1.0 - smoothstep(-aa, aa, d);
}

// 3. All RGBA values are premultiplied.
fn paint(ink: vec3f, a: f32) -> vec4f {
  return vec4f(ink * a, a);
}

fn over(bg: vec4f, fg: vec4f) -> vec4f {
  return fg + bg * (1.0 - fg.a);
}

const navy = vec3f(0.075, 0.105, 0.225);
const gold = vec3f(1.0, 0.82, 0.26);
const coral = vec3f(1.0, 0.29, 0.22);

fn grid(p: vec2f) -> f32 {
  let nearest = abs(p - 20.0 * round(p / 20.0)) * u.pixelsPerUnit;
  return 1.0 - smoothstep(0.0, 1.3, min(nearest.x, nearest.y));
}

fn drawPin(world: vec2f, pin: Transform) -> vec4f {
  let cap = (pin.fwd * vec3f(0, 0, 1)).xy;
  let r = length(world - cap) * u.pixelsPerUnit;
  var s = paint(navy, coverage(r - 19.0));
  s = over(s, paint(vec3f(1, 0.42, 0.09), coverage(r - 15.0)));
  return over(s, paint(navy, coverage(r - 4.0)));
}

fn drawEye(world: vec2f, eye: Transform) -> vec4f {
  let pupil = (eye.fwd * vec3f(5, 0, 1)).xy;
  let inEye = (eye.inv * vec3f(world, 1)).xy;

  let outline = paint(navy, coverage(length(inEye) - 16.0));
  let white = paint(vec3f(1), coverage(length(inEye) - 13.0));
  let ink = paint(navy, coverage(length(world - pupil) - 6.0));
  return over(over(outline, white), ink);
}

fn drawSticker(world: vec2f, tag: Transform) -> vec4f {
  let sticker = compose(tag, pose(vec2f(80, 0), u.stickerAngle));
  let leftEye = compose(sticker, pose(vec2f(-20, 0), 0.0));
  let rightEye = compose(sticker, pose(vec2f(20, 0), 0.0));

  let p = (sticker.inv * vec3f(world, 1)).xy;
  let d = roundBox(p, vec2f(43), 14.0);
  let outline = paint(navy, coverage(d - 2.0));
  let face = over(outline, paint(gold, coverage(d + 2.0)));
  let smile = max(abs(length(p - vec2f(0, 10)) - 18.0) - 2.0, 21.0 - p.y);
  let head = over(face, paint(navy, coverage(smile)));
  return over(over(head, drawEye(world, leftEye)), drawEye(world, rightEye));
}

fn printHills(q: vec2f) -> vec4f {
  // The sky and both hills share a space independent of the mask.
  let t = clamp((q.y + 90.0) / 130.0, 0.0, 1.0);
  let skyInk = mix(vec3f(1, 0.73, 0.42), vec3f(1, 0.97, 0.79), t);
  let sun = length(q - vec2f(-28, -35)) - 23.0;
  let sky = over(paint(skyInk, 1.0), paint(coral, coverage(sun)));

  let b = length(q - vec2f(70, 96)) - 136.0;
  let g = length(q - vec2f(-82, 134)) - 149.0;
  let blueHill = paint(vec3f(0.06, 0.18, 0.86), coverage(b));
  let greenHill = paint(vec3f(0.0, 0.60, 0.39), coverage(g));
  let back = select(blueHill, greenHill, u.blueOnTop > 0.5);
  let front = select(greenHill, blueHill, u.blueOnTop > 0.5);
  let together = over(back, front) * u.opacity;
  let separately = over(back * u.opacity, front * u.opacity);
  let hills = select(together, separately, u.each > 0.5);
  return over(sky, hills);
}

@fragment fn fragment(@builtin(position) position: vec4f) -> @location(0) vec4f {
  let cameraCenter = vec2f(0);
  let world = cameraCenter + (position.xy - u.viewport * 0.5) / u.pixelsPerUnit;
  let desk = mix(vec3f(0.925, 0.93, 0.955), vec3f(0.77, 0.79, 0.85), grid(world));
  let bg = paint(desk, 1.0);

  if (u.stage == 4.0) {
    // Squircle: one shape, yellow with a thick black border,
    // smoothly mixed between a rounded rectangle (0) and a circle (1).
    let square = roundBox(world, vec2f(75), u.corner);
    let circle = length(world) - 75.0;
    let d = mix(square, circle, u.mixAmount);
    let aa = max(0.5 * fwidth(d), 0.00001);
    let fill = 1.0 - smoothstep(-aa, aa, d);
    let stroke = 1.0 - smoothstep(4.0 - aa, 4.0 + aa, abs(d));
    let body = over(paint(vec3f(1.0, 0.78, 0.0), fill), paint(vec3f(0.1), stroke));
    return over(bg, body);
  }

  let hole = vec2f(-100, 0);
  let offset = pose(-hole, 0.0);
  let pin = pose(vec2f(-100, 0), u.angle);
  var tag = compose(pin, offset);
  if (u.stage >= 2.0) {
    // Take out the pin. Rotate the tag around its own centre.
    tag = pose(vec2f(u.slide, 0), u.angle);
  }
  let p = (tag.inv * vec3f(world, 1)).xy;
  let tagBody = roundBox(p, vec2f(140, 74), 24.0);
  let cutter = length(p - hole) - u.radius;
  let d = max(tagBody, -cutter);

  let aa = max(0.5 * fwidth(d), 0.00001);
  let fill = 1.0 - smoothstep(-aa, aa, d);
  let h = u.width * 0.5;
  let stroke = 1.0 - smoothstep(h - aa, h + aa, abs(d));
  let rim = paint(navy, stroke);

  if (u.stage < 2.0) {
    let base = mix(vec3f(0.15, 0.24, 0.84), vec3f(0.4, 0.6, 1.0), grid(p));
    let axis = min(abs(p.x), abs(p.y)) * u.pixelsPerUnit;
    let ink = mix(base, vec3f(0.7, 0.87, 1.0), 1.0 - smoothstep(0.5, 2.0, axis));
    let body = over(bg, over(paint(ink, fill), rim));
    let pinned = over(body, drawPin(world, pin));
    if (u.stage == 1.0) {
      return over(pinned, drawSticker(world, tag));
    }
    let tip = (tag.fwd * vec3f(100, 0, 1)).xy;
    let dot = length(world - tip) * u.pixelsPerUnit;
    let outline = paint(navy, coverage(dot - 15.0));
    return over(pinned, over(outline, paint(vec3f(1), coverage(dot - 11.0))));
  }

  if (u.stage == 2.0) {
    if (u.view == 1.0) { return vec4f(vec3f(fill), 1); }
    if (u.view == 2.0) { return vec4f(vec3f(stroke), 1); }
    let t = clamp((p.x + 140.0) / 280.0, 0.0, 1.0);
    let ink = mix(gold, coral, t);
    return over(bg, over(paint(ink, fill), rim));
  }

  let scenery = pose(vec2f(0), u.angle);
  let q = (scenery.inv * vec3f(world, 1)).xy;
  let landscape = printHills(select(q, p, u.view == 1.0));
  let clipped = landscape * fill;
  let result = over(clipped, rim);
  return over(bg, result);
}

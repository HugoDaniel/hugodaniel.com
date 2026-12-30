+++
title = "Drawing 2D SDFs as if they were vector shapes"
description = "I would like to draw a hole and give it a border."
date = 2026-12-29
draft = true
extra = { place = "Amadora", author = "Hugo Daniel", social_img = "/images/sdf-tag-layers.png", class = "narrow-media", modules = ["modules/sdf-tag.js"], related = ["posts/2021-03-24-infinite-grid-with-just-one-square.md", "posts/2023-08-15-sub-problems-sub-pixels.md", "posts/2026-08-07-wgslender-my-wgsl-toolchain.md"] }
+++

In this post I am going to go about doing stuff in shaders that is commonly done in 2D vector drawing apps.

I will try to reconstruct a part of the mental model of a vector drawing application but inside a fragment shader.

To start here is a common vector graphics operation: draw a circle on top of a rectangle, move it around until it sits exactly where you want it, and then subtract it to punch a hole in the rectangle.

<video autoplay muted loop playsinline preload="auto" width="1152" height="864" aria-label="The Sketch app is used to draw a rectangle, round its corners, then draw a small circle on top of it and subtract it.">
  <source src="/videos/sketch_tag.webm" type="video/webm">
  <source src="/videos/sketch_tag.mp4" type="video/mp4">
</video>

In a vector drawing app I would select both shapes and click "Subtract". I have been playing with the same idea in shaders for the [Camaradas demos](https://demozoo.org/groups/140149/), where shapes are declared as 2D Signed Distance Fields (SDFs) instead of the traditional vector approach.

Like the vector shapes, the SDFs are also resolution independent but provide a lot of cool niceties we can use easily and almost for free, such as border drawing, many kinds of masks (layer/group masks, knockout masks, masks on masks, live masks, etc... almost free), boolean ops (union, intersection etc..), deformations, new shapes made of blends/morphs of existing shapes, etc... and with simple composition approach we can also separate the shapes/geometry from their drawing style. 


## Ai laibe iu pikatchoina

Take a look at this scene from the [latest demo we did in Camaradas](https://www.youtube.com/watch?v=e9bDzH-ZOeA) for [Inércia 2026](https://2026.inercia.pt/pt/).

<video autoplay muted loop playsinline preload="auto" width="1152" height="864" aria-label="The pink bow stays on the top right corner of the yellow square as it swings beneath the clock in pikatchoina.">
  <source src="/videos/pikatchoina-pendulum.webm" type="video/webm">
  <source src="/videos/pikatchoina-pendulum.mp4" type="video/mp4">
</video>

The little yellow square is the main character (pikatchoina), and all of its parts are defined in relative positioning to it, so that they move with it (eyes, mouth, cheeks, head bow).

This is a very common approach in vector tools, we group and let layers have multiple children that can move and be transformed with them. Same thing going up, a layer has multiple parents that can affect it. In pikacthoina I want to position its parts relative to the the body (squircle) and then be done with it, regardless of what the pendulum is up to or where the body ends up. 

This is traditionally done with a transformation stack. Each element has its own internal coordinates (typically from -1 to 1, centered at 0.0) and can be placed inside another element's local coordinates, which in turn live inside yet another element, and so on, until the outermost one sits in screen space where everything finally gets drawn.

## Low budget tag

Here is a considerably lower budget version of that idea: a tag (luggage? baggage? price? who cares it's just a rectangle) hanging from a pin, with a white dot drawn on its right. The dot plays the part of being a shape living inside another shape (rectangle), just like the bow in pikatchoina: a shape living inside another shape.

With this simple demo I want to show the three coordinate systems that come into play in 2D work. The grid on the tag gives me its _local_ coordinates. The grid on the background table gives me _world_ coordinates. _Screen_ coordinates count pixels from the top left.

Relative to the center of the tag, the hole sits 100 units to its left and the dot always sits 100 units to its right.

Play a bit with the angle and keep an eye on the coordinates of the white dot.

<figure data-sdf-tag="pin">
  <img src="/images/sdf-tag-pin.png" width="1230" height="642" alt="A blue luggage tag on an orange pin. A white dot marks the opposite end of the tag.">
</figure>

### Going back and forth

Using the same mental model as the layers panel in a vector editing tool, we can build very complex 2D scenes simply by nesting shapes inside other shapes local transformations.  

<img src="/images/sketch_complex.png" alt="Sketch app with a Frame with a scene of a UFO lifting a person, the image shows the layers panel with all layers in the frame">

Each of these 2D spaces can be defined with a matrix. This also translates to SDFs, I like to keep a `Transform` struct per element, and in my case I've found it handy to have it hold two matrices instead of just one.

```wgsl
struct Transform {
  fwd: mat3x3f,
  inv: mat3x3f,
}
```

The forward matrix brings stuff into the element's space, and the inverse matrix brings stuff back out of it. Granted, I could invert the forward matrix and keep only one around, but WGSL, like other shading languages, [does not have a method to invert a matrix](https://github.com/gpuweb/gpuweb/issues/2580). Besides, I like to pay my sacrifices to the gods of memory vs compute tradeoffs.  

## Don't be a poser

There are likely some more elegant ways to compose transformations in SDF logic, but I just go with the default boring transformation stack way of doing things.

I use a helper called `pose(position, angle)` that returns a `Transform` whose `.fwd` matrix rotates around the origin and then translates to `position` (the `.inv` matrix undoes the translation first, then the rotation). It is very useful when dealing with anchor points and plays an important part of my helper toolkit of composing SDF spaces together.

<details class="sdf-pose">
<summary>The WGSL for pose</summary>

The translation `t` is a pair of numbers and the angle is a single number (`f32`) in radians. WGSL takes matrices one column at a time. The columns of the rotation matrix `r` are the rotated X and Y axes. Swapping the rows and columns (`transpose`) gives us the inverse rotation `back`.

On the way back I want `back * (point - t)`. Expanding that multiplication gives me the slightly odd-looking `-(back * t)` in the last column.

```wgsl
fn pose(t: vec2f, angle: f32) -> Transform {
  let c = cos(angle);
  let s = sin(angle);
  let r = mat2x2f(vec2f(c, s), vec2f(-s, c));
  let back = transpose(r);
  return Transform(
    mat3x3f(vec3f(r[0], 0), vec3f(r[1], 0), vec3f(t, 1)),
    mat3x3f(vec3f(back[0], 0), vec3f(back[1], 0), vec3f(-(back * t), 1))
  );
}
```

</details>

Here is an example of using an anchor point to pin a rotation.

To rotate around the hole I first shift the tag so that the hole is placed at the center. I call that translation `offset`. With the hole now at the origin, the second transform (`pin`) rotates the tag around the hole and places it on the orange pin.

The CPU sends uniforms to the shader in the `u` variable: the slider's angle in radians, plus the other settings.

```wgsl
let hole = vec2f(-100, 0);
let offset = pose(-hole, 0.0);  // -(-100) gives us the 100.
let pin = pose(vec2f(-100, 0), u.angle);
```

I want the tag to follow the pin, much like a child follows its parent in a group. To compose both `Transform`s into a single one I can use, I apply the child's offset first and the parent's transform second (the matrix on the right acts first). On the way back, I reverse the order.

```wgsl
fn compose(parent: Transform, child: Transform) -> Transform {
  return Transform(parent.fwd * child.fwd, child.inv * parent.inv);
}
```

For the `tag` I just need to combine the pin with the offset, and then use this resulting transformation to get its inner parts coordinates as if they are static, like for white dot's position on the background table I just multiply its local position by `tag.fwd`.

```wgsl
var tag = compose(pin, offset);
let tip = (tag.fwd * vec3f(100, 0, 1)).xy;
```

### Only cams

A camera is another cool concept to stack on top of all this: an independent way to pan and zoom across a set of elements, each with its own `Transform`.

With a camera I can draw and compose a big scene and then show only the parts that matter, panning and zooming around as they happen. Camera work is the base for a few scenes in the pikatchoina demo.

### Might as well draw the other eye

I put the smiley on a yellow sticker with its center halfway between the eyes, at the tag position of `(80, 0)`.

Turn the sticker around and the numbers follow the pupil on the right.

<figure data-sdf-tag="sticker">
  <img src="/images/sdf-tag-sticker.png" width="1000" height="520" alt="A yellow smiley sticker on the blue tag. Both pupils are looking to the right.">
</figure>

The sticker is a child of the tag with its own angle (`u.stickerAngle`), and both eyes are children of the sticker.

```wgsl
let sticker = compose(tag, pose(vec2f(80, 0), u.stickerAngle));
let leftEye = compose(sticker, pose(vec2f(-20, 0), 0.0));
let rightEye = compose(sticker, pose(vec2f(20, 0), 0.0));
```

I keep `pin` around to draw the orange bit and `sticker` to draw the other eye. That is my matrix stack, I can land in the middle of the face if I walk 20 units to the right of `leftEye`.

This also lets me draw both eyes with a single `drawEye(world, eye)` call per eye. Then `eye.fwd` takes the pupil all the way to the background grid, and `eye.inv` brings the point I am painting back into the eye.

```wgsl
let pupil = (eye.fwd * vec3f(5, 0, 1)).xy;
let inEye = (eye.inv * vec3f(world, 1)).xy;
```

## Drawing the hole

Back on the tag, we can draw the circle and remove it, as was the original intention.

For the tag body I use `roundBox`. It takes the point, half the size of the rectangle, and the corner radius. My go-to place for these functions is [Inigo Quilez's list](https://iquilezles.org/articles/distfunctions2d/).

```wgsl
// p is the tag space
let tagBody = roundBox(p, vec2f(140, 74), 24.0);
let cutter = length(p - hole) - u.radius;
//         ^^ the circle
```

SDFs make this kind of subtraction feel natural:
```wgsl
let d = max(tagBody, -cutter);
```

This `max` is the subtraction operation of CSG (Constructive Solid Geometry) — a set of operations that SDFs make easy: `max(tagBody, cutter)` for the intersection, and `min(tagBody, cutter)` for the union.

### A border around the hole

In SDFs, CSG is not the only thing that is one operation away: drawing the border of a shape is too. `abs(d)` is the distance to the edge, so a stroke can grow from it in both directions (inside and outside of the shape).

SDFs automatically give us the three regions of any shape: the inside (d < 0), the outside (d > 0), and the edge (d == 0).

For a border 6 units wide I want 3 units on either side of the edge. At -3 and +3 I want the same thing, so with `abs()` I can ignore the sign and use `abs(d) < 3` — the condition that draws the border whenever the code is within 3 units of d == 0.

With the border in our playground we can then smooth it out. I like to use `fwidth(d)` (an estimate of how much the distance varies across a pixel, a commonly used op for anti-aliasing) together with a `smoothstep` so the mask ramps from 0 to 1.

```wgsl
// d < 0 is inside, d > 0 is outside, d == 0 is the edge.
let inside = d < 0.0;

// abs(d) is the distance to the edge, from either side,
// so the border is wherever it stays under half the width.
let h = u.width * 0.5;  // 3 for the 6-unit border above
let border = abs(d) < h;

// Both are hard masks. To smooth them out, ramp from 0 to 1
// across one pixel. fwidth(d) is how much d varies across it.
let aa = fwidth(d);
let fill = 1.0 - smoothstep(-aa, aa, d);
let stroke = 1.0 - smoothstep(h - aa, h + aa, abs(d));
```

For the gradient I use `mix(gold, coral, t)`, mix does a lerp between two things, in this case it is used to blend two colors as `t` goes from 0 to 1 across the tag. You can also see each mask in black and white.

<figure data-sdf-tag="paint">
  <img src="/images/sdf-tag-paint.png" width="1230" height="642" alt="A gradient fills the tag. The same dark blue border goes around the tag and the hole.">
</figure>

I particularly like getting a border around the hole for free ("free" as in beer with the price of drawing the border around the rectangle).

### Daily mix of a poor-man squircle 

We can morph SDFs between one another, and while trying a few different approaches to do a squircle with some friends, we ended up going with the simple battle-tested mix of a circle and a square. Mix as in the WGSL function `mix` (the same used for the gradient) that does linear interpolation.

Try it out, and see which ratio gives out the squircle you like the most:

<figure data-sdf-tag="squircle">
  <img src="/images/sdf-tag-squircle.svg" width="1000" height="520" alt="A yellow squircle with a thick black border, halfway between a square and a circle.">
</figure>

## Pre-multiplied layers

Another tool in the SDF vector toolkit is using premultiplied alpha when drawing the final image. That is, you keep the color in a vec4f just like normal people do, but then its r,g,b components are kept already multiplied with the alpha instead of being solid:

```wgsl
fn paint(ink: vec3f, a: f32) -> vec4f {
  return vec4f(ink * a, a);
}
```

Why bother? This allows for the final image rendering order to be easily composed in the shader, as a last pass after the geometry is done, no need to keep track of blending because it is always carried over.

To put the foreground (`fg`) over the background (`bg`) I just add it to whatever is still visible of the background. At 0.4 alpha (`fg.a`) we see 60% of the background. Here is the `over` that I use a lot when deciding the rendering order of things:

```wgsl
fn over(bg: vec4f, fg: vec4f) -> vec4f {
  return fg + bg * (1.0 - fg.a);
}
```

I can fade each hill or fade the group. At 50% opacity, what should the alpha be where the hills overlap? (once an opaque sky is back there, the answer is always 100%, work it out before the sky goes in behind them).

<figure data-sdf-tag="layers">
  <img src="/images/sdf-tag-layers.png" width="1230" height="642" alt="A green hill in front of a blue one, with a red sun above them. The grid shows through the hole.">
</figure>

Through the green hill I can see 50% of the blue hill, which was itself already at 50% opacity, that gives us 50% + 25% = 75%. Click "Group" and we get 50% throughout.

Here `back` and `front` are the two opaque hills with the colors are premultiplied, I can multiply the whole layer by the opacity from the slider (`u.opacity`, between 0 and 1).

```wgsl
let separately = over(back * u.opacity, front * u.opacity);
let together = over(back, front) * u.opacity;
```

To bring the blue hill to the front, all I did was swap the arguments to `over`, which could also be done without premultiplied colors, but this expressive elegance composes nicely and speaks to me in a tone I really like.

### The landscape is a lie!

Every shape in the scene has a coordinate system of its own. The tag paints from `p`, the hills from `q`, and they are distinct, but we can make them feel like they are the same by making them travel together and a mask (which is just a fill that is painted with another set of SDFs instead of a solid color).

This mask works as a clipping region for whatever is in the fill of it, in this case the landscape. The illusion of having them share some attributes even survives rotation, because the hills happen to share the tag's angle. It is the slide that gives it away when the window moves but the view behind it does not.

```wgsl
let p = toTag(world);   // this pixel, as the tag sees it
let q = toTable(world); // this pixel, as the table sees it

let hillsAt = select(q, p, printedOnTag); 
let landscape = drawHills(hillsAt);

let result = over(landscape * fill, border); // window, then border on top
```

Slide the tag again. The sun now rides along with it, just like the white dot.

### And the bow?

In [pikatchoina](https://www.youtube.com/watch?v=e9bDzH-ZOeA&t=56s) the bow is made up of 3 quadrilaterals drawn in the local coordinates of the yellow square. I used `min` to join them and filled the whole thing with a solid color.

This being a demoscene production, I had to put a tunnel somewhere, and not just any tunnel, this is the bonzomatic default tunnel ahah.

<div class="sdf-bows">
  <img src="/images/pikatchoina-bow-solid.png" width="1440" height="1080" alt="The yellow square hanging from the pendulum with a solid pink bow.">
  <img src="/images/pikatchoina-bow-tunnel.png" width="1440" height="1080" alt="The same bow filled with a pink tunnel centered on the knot.">
</div>

The nice thing about using the coordinates of the square for the tunnel as well is that I can draw a single tunnel across the 3 pieces of the bow and have its center stay put in the knot.

Somewhere in between these two pictures [the square fell off the clock](https://www.youtube.com/watch?v=e9bDzH-ZOeA&t=22s) using these same techniques.  

<video autoplay muted loop playsinline preload="auto" width="1152" height="864" aria-label="The yellow square wakes up, comes loose from the pendulum and spins away with its pink bow still in place.">
  <source src="/videos/pikatchoina-fall.webm" type="video/webm">
  <source src="/videos/pikatchoina-fall.mp4" type="video/mp4">
</video>

As far as the square is concerned, the bow hasn't moved.


## Conclusion

I present three concepts that allow for a layered approach to 2D SDFs and approximate its conceptual model to the one of vector drawing apps:

1. a hierarhcy of stacked transformations that can be used to pose SDFs around and compose them in relation to each other
1. SDF tricks like drawing borders and using boolean ops and using mix to morph shapes 
1. composing the drawing order through pre-multiplied alpha


<style>
.sdf-pose summary { cursor: pointer; font-weight: 500; }
figure[data-sdf-tag] {
  margin: 2rem auto;
  max-width: 35rem;
  font: 0.9rem/1.5 var(--sans-serif);
  font-variant-numeric: tabular-nums;
  accent-color: #2441c7;
}
main article figure[data-sdf-tag] img, figure[data-sdf-tag] canvas {
  display: block;
  width: 100%;
  max-width: 100%;
  height: auto;
  border-radius: 6px;
}
main article figure[data-sdf-tag] img[hidden] { display: none; }
.tag-bar {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 1rem;
  padding: 0.6rem 0;
  border-bottom: 1px solid #8886;
}
.tag-bar output { font: 0.79rem/1.6 ui-monospace, monospace; }
.tag-bar output span { display: inline-block; margin-right: 1em; white-space: nowrap; }
.tag-bar button { padding: 0.2rem; background: none; border: 0; color: inherit; text-decoration: underline; cursor: pointer; }
.tag-controls {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(min(13rem, 100%), 1fr));
  gap: 0.75rem 1.5rem;
  padding-top: 0.75rem;
}
.tag-slider span { float: right; }
.tag-slider input { display: block; width: 100%; margin: 0.3rem 0; cursor: pointer; }
.tag-controls fieldset { border: 0; padding: 0; margin: 0; min-width: 0; }
.tag-controls legend { font-weight: 500; padding: 0; }
.tag-controls fieldset label { display: inline-block; padding: 0.2rem 0.8rem 0.2rem 0; cursor: pointer; }
.tag-controls input[type="radio"] { margin: 0; vertical-align: middle; }
[data-sdf-tag="paint"] fieldset, [data-sdf-tag="layers"] fieldset:last-child { grid-column: 1 / -1; }
.sdf-bows { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(15rem, 100%), 1fr)); gap: 0.75rem; }
.sdf-bows img { width: 100%; }
@media (max-width: 37rem) {
  .tag-bar output span { display: block; margin: 0; }
}
@media (prefers-color-scheme: dark) {
  figure[data-sdf-tag] { accent-color: var(--dark-link-color); color-scheme: dark; }
}
</style>

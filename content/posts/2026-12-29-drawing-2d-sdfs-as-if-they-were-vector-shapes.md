+++
title = "Drawing 2D SDFs as if they were vector shapes"
description = "I would like to draw a hole and give it a border."
date = 2026-12-29
draft = true
extra = { place = "Amadora", author = "Hugo Daniel", social_img = "/images/sdf-tag-layers.png", class = "narrow-media", modules = ["modules/sdf-tag.js"], related = ["posts/2021-03-24-infinite-grid-with-just-one-square.md", "posts/2023-08-15-sub-problems-sub-pixels.md", "posts/2026-08-07-wgslender-my-wgsl-toolchain.md"] }
+++

In this post I am going to go about doing stuff in shaders that is commonly done in 2D vector drawing apps, in the hope of trying to reconstruct a part of the mental model of a vector drawing application but inside a fragment shader.

Suppose I would like to draw a hole and give it a border.

In a vector drawing app I would draw a rectangle, put a circle on top of it and move the circle around until it sits exactly where I want it. Then I would select both shapes and click "Subtract".

<video autoplay muted loop playsinline preload="auto" width="1152" height="864" aria-label="The Sketch app is used to draw a rectangle, round its corners, then draw a small circle on top of it and subtract it.">
  <source src="/videos/sketch_tag.webm" type="video/webm">
  <source src="/videos/sketch_tag.mp4" type="video/mp4">
</video>

I have been playing with the same idea in shaders for the [Camaradas demos](https://demozoo.org/groups/140149/). Here I will try to reconstruct part of the mental model of a vector drawing app inside a fragment shader.

I use 2D signed distance fields (SDFs) for the shapes, that is, instead of using the regular vector primitives made of vertices and curves I will use distances. A circle is done with an SDF by knowing the distance of every pixel to its border, a pixel can be outside, inside or on the edge.

## Ai laibe iu pikatchoina

Take a look at this scene from the [latest demo we did in Camaradas](https://www.youtube.com/watch?v=e9bDzH-ZOeA) for [Inércia 2026](https://2026.inercia.pt/pt/).

<video autoplay muted loop playsinline preload="auto" width="1152" height="864" aria-label="The pink bow stays on the top right corner of the yellow square as it swings beneath the clock in pikatchoina.">
  <source src="/videos/pikatchoina-pendulum.webm" type="video/webm">
  <source src="/videos/pikatchoina-pendulum.mp4" type="video/mp4">
</video>

The little yellow square/squircle is the main character (pikatchoina) and in it I want to position the eyes, mouth, cheeks and head bow relative to the body (a squircle) and then be done with it, regardless of what the pendulum is up to or where the body ends up.

In a vector drawing app I would group all those layers and then put the group inside the pendulum group. In the shader I do much the same thing with a transformation stack where the bow has a position on the square, the square has a position on the pendulum, and so on.

## Low budget tag

For a considerably lower budget version of that idea I have a tag (luggage? baggage? price? who cares, it's just a rectangle) hanging from a pin, with a white dot in it that plays the part of the bow.

With this simple demo I want to show the three coordinate systems that come into play in 2D work, the _local_ coordinate space (the grid on the tag), the _world_ coordinate space (where is the tag placed in the "world", this is the grid on the table), and finally the _screen_ which counts the pixels from top left. 

The hole sits 100 units to the left of the center of the tag and the white dot sits 100 units to the right, both have their local coordinate system inside, but are part of the tag local coordinate system, and all of them have some coordinates in the world, and in the screen (if visible).

Play a bit with the angle and keep an eye on the coordinates of the white dot and notice that some of them stay static.

<figure data-sdf-tag="pin">
  <img src="/images/sdf-tag-pin.png" width="1230" height="642" alt="A blue luggage tag on an orange pin. A white dot marks the opposite end of the tag.">
</figure>

### Only cams

Cameras are cool because they allow us to maintain the scene in its world coordinats and only change which parts of it that are being visible.

For instance the zoom in the example, only the screen coordinates change, as the tag is still in the same place on the table.

In pikatchoina I used a camera to pan and zoom around a much bigger scene, and introducing elements or animating them as we pan around.

### Going back and forth

When I am putting together a more complicated scene I like to think of the layers panel in vector drawing apps. These layer panels tend to reflect the hierarchy that we have in a given area, and each layer can be positioned inside another layer and be affected by its hierarchy of changes.

<img src="/images/sketch_complex.png" alt="Sketch showing a UFO lifting a person and the layers that make up the scene.">

In the shader I keep a `Transform` struct per element that holds two matrices instead of just one.

```wgsl
struct Transform {
  fwd: mat3x3f,
  inv: mat3x3f,
}
```

I use `tag.fwd` to take a point on the tag (say, the white dot) out to the parent (which is table in the example above). I use `tag.inv` to go the other way and find out where the point I am painting falls on the tag.

I know I could keep just the forward matrix and invert it myself, but WGSL [does not have a built-in function to invert a matrix](https://github.com/gpuweb/gpuweb/issues/2580) and besides, I like to pay my sacrifices to the gods of memory vs compute tradeoffs.

## Don't be a poser

I use a helper called `pose(position, angle)` that returns a `Transform` whose `.fwd` matrix rotates around the origin and then translates to `position`. The `.inv` matrix undoes the translation first, then the rotation.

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

For rotation anchor points I offset the shape so that the anchor point is at the center, and the apply pose again to bring it back to where it was and rotate at the same time:

```wgsl
let hole = vec2f(-100, 0);
let offset = pose(-hole, 0.0);
let pin = pose(vec2f(-100, 0), u.angle);  // Slider angle in radians.
```

Once I have the tag hanging from the pin, I would like to forget all about how I got it there. I use a generic simple `compose` function that puts two transforms together and out comes another `Transform` that takes me all the way from the tag to the table and back.

```wgsl
fn compose(parent: Transform, child: Transform) -> Transform {
  return Transform(parent.fwd * child.fwd, child.inv * parent.inv);
}
```

This means that the tag is the composition of the pin and offset above, and I then just use the `tag` output transform around.

```wgsl
var tag = compose(pin, offset);
let tip = (tag.fwd * vec3f(100, 0, 1)).xy;
```

### Might as well draw the other eye

Composing transforms is super useful and can be used to create complex shapes that are just made of simple SDFs primitives. 

Here is a sticker on the tag that can be turn around: 

<figure data-sdf-tag="sticker">
  <img src="/images/sdf-tag-sticker.png" width="1000" height="520" alt="A yellow smiley sticker on the blue tag. Both pupils are looking to the right.">
</figure>

The sticker is a child of the tag with its own angle (`u.stickerAngle`), and both eyes are children of the sticker.

```wgsl
let sticker = compose(tag, pose(vec2f(80, 0), u.stickerAngle));
let leftEye = compose(sticker, pose(vec2f(-20, 0), 0.0));
let rightEye = compose(sticker, pose(vec2f(20, 0), 0.0));
```

I can still use `pin` to draw the orange bit and `sticker` to draw the face.

This also lets me draw both eyes with a single `drawEye(world, eye)` call per eye, where `eye.fwd` takes the pupil all the way to the background grid, and `eye.inv` brings the point I am painting back into the eye.

```wgsl
let pupil = (eye.fwd * vec3f(5, 0, 1)).xy;
let inEye = (eye.inv * vec3f(world, 1)).xy;
```

## Drawing the hole

Back to the hole I wanted to draw in the first place.

For the tag body I use `roundBox` to draw a rectangle with rounded corners, there are a lot of these 2D functions in [Inigo Quilez's list](https://iquilezles.org/articles/distfunctions2d/).

```wgsl
let p = (tag.inv * vec3f(world, 1)).xy;
let tagBody = roundBox(p, vec2f(140, 74), 24.0);
let cutter = length(p - hole) - u.radius; // the circle
```

Then subtract it, in SDF jargon this means doing the max of the two distances (intersection) but with one of them flipped so that it gets removed from the inside of the other (distance is negative inside of a shape). 

```wgsl
let d = max(tagBody, -cutter);
```

That is my "Subtract" button, for the other common CSG (Constructive Solid Geometry) operations I use `max(tagBody, cutter)` for the intersection and `min(tagBody, cutter)` for the union.

### A border around the hole

After the subtraction, `d` is zero along the outside edge of the tag and all the way around the hole.

For a border 6 units wide I want 3 units on either side of the edge, 3 and -3, but I can ignore the sign and use `abs(d) < 3` as the condition to know if this pixel is part of the border.

```wgsl
let h = u.width * 0.5;  // 3 for a 6-unit border
let inside = d < 0.0;
let border = abs(d) < h;
```

This works but makes the edges too hard, to smooth them out I use `fwidth(d)` to estimate how much the distance varies across a pixel, then use `smoothstep` around the same two cutoffs.

```wgsl
let aa = fwidth(d);
let fill = 1.0 - smoothstep(-aa, aa, d);
let stroke = 1.0 - smoothstep(h - aa, h + aa, abs(d));
```

For the gradient I use `mix(gold, coral, t)`, this function is the WGSL linear interpolation function (lerp), which means we can go from one color to another accross the tag (t) and get that nice gradient from gold to coral.

<figure data-sdf-tag="paint">
  <img src="/images/sdf-tag-paint.png" width="1230" height="642" alt="A gradient fills the tag. The same dark blue border goes around the tag and the hole.">
</figure>

I particularly like getting a border around the hole for free ("free" as in beer, where beer costs the price of drawing the border around the rectangle).

### Daily mix of a poor man's squircle

Remember the yellow squircle in pikatchoina? After trying a few ways of drawing a squircle with some friends, we ended up mixing a square and a circle. Same `mix` as in the gradient, only this time we interpolate between two distances, effectively morphing the shapes, we can do this with any complex or composed SDF shape.

```wgsl
let square = roundBox(world, vec2f(75), u.corner);
let circle = length(world) - 75.0;
let d = mix(square, circle, u.mixAmount);
```

Try it out and see which ratio gives you the squircle you like the most.

<figure data-sdf-tag="squircle">
  <img src="/images/sdf-tag-squircle.svg" width="1000" height="520" alt="A yellow squircle with a thick black border, halfway between a square and a circle.">
</figure>

## Premultiplied layers

I replaced the gradient on the tag with a little landscape, made of two big circles for the hills and, for the sake of variety, a circle for the sun.

Try fading the hills as a group and then each hill separately.

<figure data-sdf-tag="layers">
  <img src="/images/sdf-tag-layers.png" width="1230" height="642" alt="A green hill in front of a blue one, with a red sun above them. The grid shows through the hole.">
</figure>

I like to use premultiplied alpha when I paint a shape, the "rgb" components of a color are already multiplied with the alpha, and well the alpha is just alpha.

```wgsl
fn paint(color: vec3f, a: f32) -> vec4f {
  return vec4f(color * a, a);
}
```

This allows me to use a "mix" style approach to the layers drawing order in a simple composable function: 

```wgsl
fn over(bg: vec4f, fg: vec4f) -> vec4f {
  return fg + bg * (1.0 - fg.a);
}
```

To bring the blue hill to the front I just swap the arguments to `over`.

What I like about `over` is that it does for layers what `compose` does for transforms where I put two layers together and get another layer.

Do you want one hill or a whole group? who cares, the result is still premultiplied, so I just multiply the `vec4f` by the opacity to fade it.

```wgsl
let together = over(back, front) * u.opacity;
let separately = over(back * u.opacity, front * u.opacity);
```

And if I use the tag's `fill` as the opacity of the whole landscape, I have myself a mask.

### The landscape is a lie!

What if I had an opacity slider per pixel?

I would turn it all the way up on the tag, all the way down outside it and in the hole, and leave it somewhere in between along the edges.

Hang on, I have already drawn that. Go back a bit and select "Fill mask".

When I put the hills over the sky I still get a premultiplied color. So I can fade the whole landscape just like I faded the hills, only this time I use `fill` in place of `u.opacity`.

```wgsl
let landscape = over(sky, hills);
let clipped = landscape * fill; // mask!
```

The mask tells me how much of the landscape I get to see at each point. It says absolutely nothing about where I put the sun.

I gave the tag and the landscape the same rotation to help sell the lie, they rotate together, but then it's the translation that gives it away.

If I apply it to the mask alone I get a little window onto the landscape but if I apply it to both I get the landscape feel like it is printed on the tag (and it is, shaders are printers, so it arguably is printed by "logic").

### And the bow?

In [pikatchoina](https://www.youtube.com/watch?v=e9bDzH-ZOeA&t=56s) the head bow is made up of 3 quadrilaterals drawn in the local coordinates of the yellow square. I used `min` to join them and filled the whole thing with a solid color.

This being a demoscene production, I had to put a tunnel somewhere and not just any tunnel! This is the Bonzomatic default tunnel ahah.

<div class="sdf-bows">
  <img src="/images/pikatchoina-bow-solid.png" width="1440" height="1080" alt="The yellow square hanging from the pendulum with a solid pink bow.">
  <img src="/images/pikatchoina-bow-tunnel.png" width="1440" height="1080" alt="The same bow filled with a pink tunnel centered on the knot.">
</div>

I did much the same thing here as with the landscape printed on the tag. I used the bow as a mask and drew a single tunnel across all 3 pieces in the coordinates of the square. That way the center of the tunnel stays put in the knot.

Somewhere in between these two pictures [the square fell off the clock](https://www.youtube.com/watch?v=e9bDzH-ZOeA&t=22s).

<video autoplay muted loop playsinline preload="auto" width="1152" height="864" aria-label="The yellow square wakes up, comes loose from the pendulum and spins away with its pink bow still in place.">
  <source src="/videos/pikatchoina-fall.webm" type="video/webm">
  <source src="/videos/pikatchoina-fall.mp4" type="video/mp4">
</video>

As far as the square is concerned, the bow hasn't moved.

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

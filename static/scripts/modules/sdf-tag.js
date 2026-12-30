// All figures use the same shader. Only redraw the one being edited.
const figures = document.querySelectorAll("figure[data-sdf-tag]");

function slider(name, label, min, max, value, step = 1) {
  return `<label class="tag-slider">${label}
    <span data-value="${name}"></span>
    <input type="range" name="${name}" min="${min}" max="${max}"
      step="${step}" value="${value}" aria-label="${label}">
  </label>`;
}

function choices(name, label, options) {
  return `<fieldset><legend>${label}</legend>${options.map((option, i) =>
    `<label><input type="radio" name="${name}" value="${i}" ${i ? "" : "checked"}> ${option}</label>`
  ).join("")}</fieldset>`;
}

const examples = {
  pin: {
    stage: 0,
    controls: slider("angle", "Tag angle", -24, 24, -11)
      + slider("zoom", "Camera zoom", 0.7, 1.5, 1, 0.01),
  },
  sticker: {
    stage: 1,
    controls: slider("angle", "Tag angle", -12, 12, 0)
      + slider("stickerAngle", "Sticker angle", -90, 90, 0),
  },
  paint: {
    stage: 2,
    controls: slider("radius", "Hole radius", 9, 28, 17)
      + slider("width", "Stroke width", 1, 14, 6)
      + choices("view", "Show", ["Paint", "Fill mask", "Stroke mask"]),
  },
  layers: {
    stage: 3,
    controls: slider("opacity", "Hill opacity", 0, 100, 50)
      + slider("slide", "Slide tag", -42, 42, 0)
      + choices("fade", "Apply opacity to", ["Group", "Each hill"])
      + choices("front", "Hill in front", ["Green", "Blue"])
      + choices("view", "Landscape", ["Behind the tag", "Printed on the tag"]),
  },
  squircle: {
    stage: 4,
    controls: slider("mix", "Mix", 0, 100, 50)
      + slider("corner", "Corner radius", 0, 40, 20),
  },
};

function setup(figure, device, pipeline, format) {
  const { stage, controls } = examples[figure.dataset.sdfTag];
  const poster = figure.querySelector("img");
  const canvas = document.createElement("canvas");
  canvas.width = 1000;
  canvas.height = 520;
  canvas.setAttribute("role", "img");
  canvas.setAttribute("aria-label", poster.alt);
  const context = canvas.getContext("webgpu");
  context.configure({ device, format });

  const buffer = device.createBuffer({
    size: 64, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST,
  });
  const bindGroup = device.createBindGroup({
    layout: pipeline.getBindGroupLayout(0),
    entries: [{ binding: 0, resource: { buffer } }],
  });

  const form = document.createElement("form");
  form.innerHTML = `<div class="tag-bar"><output></output><button type="reset">Reset</button></div>
    <div class="tag-controls">${controls}</div>`;
  const status = form.querySelector(".tag-bar output");
  const values = form.querySelectorAll("[data-value]");
  if (stage === 0 || stage === 1) {
    status.innerHTML = "<span></span> <span></span> <span></span>";
  }

  function draw() {
    const settings = {};
    for (const [name, value] of new FormData(form)) settings[name] = Number(value);
    const { angle = -7, stickerAngle = 0, zoom = stage === 1 ? 1 : 1.3,
      radius = 17, width = 6, view = 0,
      opacity = 50, slide = 0, fade = 0, front = 0, mix = 50, corner = 20 } = settings;
    const radians = angle * Math.PI / 180;
    const pixelsPerUnit = zoom * 2;
    const a = opacity / 100;

    const labels = { angle: angle + "°", stickerAngle: stickerAngle + "°",
      zoom: zoom.toFixed(2) + "×", opacity: opacity + "%", mix: mix + "%" };
    for (const output of values) {
      const key = output.dataset.value;
      output.textContent = labels[key] ?? settings[key];
    }
    const pair = (x, y) => `(${x.toFixed(1)}, ${y.toFixed(1)})`;
    if (stage === 0) {
      const x = -100 + 200 * Math.cos(radians);
      const y = 200 * Math.sin(radians);
      const [local, world, screen] = status.children;
      local.textContent = "Local (100, 0)";
      world.textContent = "World " + pair(x, y);
      screen.textContent = "Screen " + pair(500 + x * pixelsPerUnit, 260 + y * pixelsPerUnit);
    } else if (stage === 1) {
      // Same pin, tag, sticker and right eye as in the shader. DOMMatrix takes degrees.
      const rightEye = new DOMMatrix()
        .translate(-100, 0).rotate(angle)
        .translate(100, 0)
        .translate(80, 0).rotate(stickerAngle)
        .translate(20, 0);
      const pupil = rightEye.transformPoint({ x: 5, y: 0 });
      const [eye, sticker, table] = status.children;
      eye.textContent = "Eye (5, 0)";
      sticker.textContent = "Sticker (25, 0)";
      table.textContent = "Table " + pair(pupil.x, pupil.y);
    } else if (stage === 2) {
      status.value = view === 1 ? "Fill   d < 0" : `Stroke   −${width / 2} < d < ${width / 2}`;
    } else if (stage === 4) {
      status.value = `Square ${100 - mix}% · Circle ${mix}%`;
    } else {
      const alpha = fade ? a + a * (1 - a) : a;
      status.value = `Overlap alpha ${Number((alpha * 100).toFixed(2))}%`;
    }

    device.queue.writeBuffer(buffer, 0, new Float32Array([
      canvas.width, canvas.height, stage, radians, pixelsPerUnit, radius,
      width, view, a, slide, fade, front, stickerAngle * Math.PI / 180,
      mix / 100, corner,
    ]));
    const encoder = device.createCommandEncoder();
    const pass = encoder.beginRenderPass({
      colorAttachments: [{
        view: context.getCurrentTexture().createView(),
        loadOp: "clear", storeOp: "store",
      }],
    });
    pass.setPipeline(pipeline);
    pass.setBindGroup(0, bindGroup);
    pass.draw(3);
    pass.end();
    device.queue.submit([encoder.finish()]);
  }

  form.addEventListener("input", draw);
  form.addEventListener("reset", () => requestAnimationFrame(draw));
  figure.append(canvas, form);
  draw();
  poster.hidden = true;
}

function showPosters() {
  for (const figure of figures) {
    const poster = figure.querySelector("img");
    poster.hidden = false;
    figure.replaceChildren(poster);
  }
}

async function start() {
  const adapter = await navigator.gpu?.requestAdapter();
  if (!adapter) return;
  const response = await fetch(new URL("./sdf-tag.wgsl", import.meta.url));
  if (!response.ok) throw new Error("Could not load the luggage tag shader");
  const code = await response.text();
  const device = await adapter.requestDevice();
  device.lost.then(showPosters);
  device.addEventListener("uncapturederror", showPosters);
  const format = navigator.gpu.getPreferredCanvasFormat();
  const module = device.createShaderModule({ code });
  const pipeline = await device.createRenderPipelineAsync({
    layout: "auto",
    vertex: { module, entryPoint: "vertex" },
    fragment: { module, entryPoint: "fragment", targets: [{ format }] },
  });
  for (const figure of figures) setup(figure, device, pipeline, format);
}

start().catch(error => {
  console.error(error);
  showPosters();
});

/// <reference types="@webgpu/types" />

import {
  bind,
  createBindGroup,
  createBindGroupLayout,
  createPipelineLayout,
  Device,
  type Buffer,
} from "@vgpu/core";

export type OpticalUniformFrame = {
  readonly width: number;
  readonly height: number;
  readonly time: number;
  readonly progress: number;
  readonly pointerX: number;
  readonly pointerY: number;
  readonly dark: number;
  readonly sweep: number;
};

export type VgpuSurfaceRenderer = {
  render(frame: OpticalUniformFrame): boolean;
  dispose(): void;
};

export type SharedDeviceRecord = {
  readonly device: Device;
  readonly format: GPUTextureFormat;
  readonly lossListeners: Set<() => void>;
};

let sharedPromise: Promise<SharedDeviceRecord | null> | null = null;
let sharedRecord: SharedDeviceRecord | null = null;

export async function acquireSharedDevice(): Promise<SharedDeviceRecord | null> {
  if (sharedRecord) {
    return sharedRecord;
  }
  if (sharedPromise) {
    return sharedPromise;
  }
  if (typeof navigator === "undefined" || !("gpu" in navigator) || !navigator.gpu) {
    return null;
  }

  sharedPromise = (async () => {
    try {
      const adapter = await navigator.gpu.requestAdapter({ powerPreference: "low-power" });
      if (!adapter) {
        return null;
      }
      const gpuDevice = await adapter.requestDevice();
      const format = navigator.gpu.getPreferredCanvasFormat();
      const device = new Device(gpuDevice, adapter.info ?? null);
      const lossListeners = new Set<() => void>();
      const record: SharedDeviceRecord = { device, format, lossListeners };
      sharedRecord = record;

      void gpuDevice.lost.then(() => {
        if (sharedRecord === record) {
          sharedRecord = null;
          sharedPromise = null;
        }
        for (const listener of lossListeners) {
          listener();
        }
        lossListeners.clear();
      });

      return record;
    } catch {
      sharedPromise = null;
      return null;
    }
  })();

  return sharedPromise;
}

const FULLSCREEN_VERTEX_WGSL = /* wgsl */ `
struct VertexOut {
  @builtin(position) pos: vec4<f32>,
  @location(0) uv: vec2<f32>,
};

@vertex
fn vs_main(@builtin(vertex_index) idx: u32) -> VertexOut {
  var positions = array<vec2<f32>, 3>(
    vec2<f32>(-1.0, -3.0),
    vec2<f32>(3.0, 1.0),
    vec2<f32>(-1.0, 1.0),
  );
  let p = positions[idx];
  var out: VertexOut;
  out.pos = vec4<f32>(p, 0.0, 1.0);
  out.uv = vec2<f32>(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
  return out;
}
`;

const SHARED_OPTICS_WGSL = /* wgsl */ `
struct Uniforms {
  resolution: vec2<f32>,
  time: f32,
  progress: f32,
  pointer: vec2<f32>,
  dark: f32,
  sweep: f32,
};

@group(0) @binding(0) var<uniform> u: Uniforms;

const LEAN_RAD: f32 = 0.45204027;
const FRESNEL_F0: f32 = 0.0362;
const SHIFT_R: f32 = 0.15262;
const SHIFT_G: f32 = 0.15686;
const SHIFT_B: f32 = 0.16097;

fn rot2d(p: vec2<f32>, a: f32) -> vec2<f32> {
  let c = cos(a);
  let s = sin(a);
  return vec2<f32>(c * p.x - s * p.y, s * p.x + c * p.y);
}

fn sdRoundedBox(p: vec2<f32>, b: vec2<f32>, r: f32) -> f32 {
  let q = abs(p) - b + vec2<f32>(r, r);
  return length(max(q, vec2<f32>(0.0))) + min(max(q.x, q.y), 0.0) - r;
}

fn sdSegment(p: vec2<f32>, a: vec2<f32>, b: vec2<f32>) -> f32 {
  let pa = p - a;
  let ba = b - a;
  let h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-6), 0.0, 1.0);
  return length(pa - ba * h);
}

fn prismGradient(t: f32) -> vec3<f32> {
  let cobalt = vec3<f32>(0.184, 0.435, 0.894);
  let ice = vec3<f32>(0.749, 0.894, 1.0);
  let copper = vec3<f32>(1.0, 0.663, 0.369);
  if (t < 0.52) {
    return mix(cobalt, ice, clamp(t / 0.52, 0.0, 1.0));
  }
  return mix(ice, copper, clamp((t - 0.52) / 0.48, 0.0, 1.0));
}

fn latticePattern(px: vec2<f32>, spacing: f32, radius: f32) -> f32 {
  let cell = fract(px / spacing + 0.5) - 0.5;
  let d = length(cell * spacing);
  return 1.0 - smoothstep(radius - 0.55, radius + 0.55, d);
}
`;

export const GLASS_MARK_WGSL = /* wgsl */ `
${FULLSCREEN_VERTEX_WGSL}
${SHARED_OPTICS_WGSL}

// Pinned SVG <clipPath> in download-glass-mark.tsx is the sole silhouette mask from docs/assets/vetro-mark.svg.
// This shader fills 100% of the left (Mac) and right (Client) half-planes split cleanly along the 32-unit diagonal
// seam corridor so every pixel inside either master path receives full optical shading with zero missing corners.

fn seamCenterX(y: f32) -> f32 {
  return 204.5 + 0.48526 * (y - 143.6);
}

@fragment
fn fs_main(@location(0) uv: vec2<f32>) -> @location(0) vec4<f32> {
  // Normalize to the 512x512 master coordinate space
  let g = uv * 512.0;

  // Seam closes smoothly from 3/16 (extra 28 units each side) to pinned 1/16 (0 extra)
  let settle = smoothstep(0.0, 1.0, u.progress);
  let extraSep = (1.0 - settle) * 28.0;

  let lightDir = normalize(vec3<f32>(-0.46 + (u.pointer.x - 0.5) * 0.34, -0.58 + (u.pointer.y - 0.5) * 0.24, 0.68));
  let viewDir = vec3<f32>(0.0, 0.0, 1.0);
  let halfVec = normalize(lightDir + viewDir);

  let sweepLine = mix(110.0, 420.0, u.sweep);
  let sweepGlow = exp(-pow((g.y - sweepLine) / 50.0, 2.0)) * (1.0 - smoothstep(0.7, 1.0, u.sweep) * 0.60);

  // Split cleanly down the 32-unit diagonal seam corridor between macPane and clientPane
  let isRightPane = g.x >= seamCenterX(g.y);

  var col = vec3<f32>(0.0);
  var alpha = 1.0;

  if (!isRightPane) {
    // LEFT PANE (Mac): solid architectural white-mineral satin shifted with the closing seam
    let pL = g + vec2<f32>(extraSep, 0.0);
    let macGrad = clamp((pL.x - 71.0) / 240.0 * 0.55 + (pL.y - 138.0) / 272.0 * 0.45, 0.0, 1.0);
    let bevelN = normalize(vec3<f32>((pL.x - 190.0) * 0.0025, (pL.y - 274.0) * 0.0022, 1.0));
    let spec = pow(max(dot(bevelN, halfVec), 0.0), 64.0) * 0.26;
    let baseMac = mix(vec3<f32>(0.985, 0.982, 0.974), vec3<f32>(0.875, 0.868, 0.848), macGrad);
    col = baseMac + vec3<f32>(1.0) * (spec + sweepGlow * 0.14);
    alpha = 0.99;
  } else {
    // RIGHT PANE (iPhone / iPad): clear optical glass refracting the dot lattice (n=1.47, RGB dispersion)
    let pR = g - vec2<f32>(extraSep, 0.0);
    let dUpperSeam = sdSegment(pR, vec2<f32>(325.3, 143.6), vec2<f32>(274.6, 249.7));
    let dLowerSeam = sdSegment(pR, vec2<f32>(274.6, 249.7), vec2<f32>(330.2, 366.0));
    let dSeam = min(dUpperSeam, dLowerSeam);

    let dOuter = sdSegment(pR, vec2<f32>(441.0, 152.4), vec2<f32>(337.4, 366.0));
    let bevelFactor = 1.0 - smoothstep(0.0, 24.0, min(dSeam, dOuter));
    let tiltX = select(0.45, -0.45, dSeam < dOuter);
    let N = normalize(vec3<f32>(tiltX * bevelFactor, (pR.y - 252.0) * 0.0018, 1.0));
    let fresnel = FRESNEL_F0 + (1.0 - FRESNEL_F0) * pow(1.0 - clamp(dot(N, viewDir), 0.0, 1.0), 4.5);
    let spec = pow(max(dot(N, halfVec), 0.0), 84.0) * 0.52;

    // Displace background dot lattice sideways by 0.157 * thickness
    let thickness = 88.0;
    let lR = latticePattern(pR + vec2<f32>(SHIFT_R * thickness, 0.0) + N.xy * 10.0, 24.0, 2.5);
    let lG = latticePattern(pR + vec2<f32>(SHIFT_G * thickness, 0.0) + N.xy * 10.0, 24.0, 2.5);
    let lB = latticePattern(pR + vec2<f32>(SHIFT_B * thickness, 0.0) + N.xy * 10.0, 24.0, 2.5);

    let glassBody = vec3<f32>(0.16, 0.21, 0.29) + vec3<f32>(lR, lG, lB) * vec3<f32>(0.68, 0.86, 1.0) * 0.52;
    let refl = vec3<f32>(0.90, 0.95, 1.0) * (0.34 + sweepGlow * 0.52);
    var outR = mix(glassBody, refl, clamp(fresnel * 1.5 + 0.14, 0.0, 0.72)) + vec3<f32>(1.0) * spec;

    // Single lit inner seam cut edge hugging the pinned clientPane seam segments
    let seamEdge = 1.0 - smoothstep(2.0, 8.5, dSeam);
    let prismT = clamp((pR.y - 138.0) / 230.0, 0.0, 1.0);
    outR = mix(outR, prismGradient(prismT), seamEdge * 0.94);

    // Subtle outer crystal rim
    let outerRim = (1.0 - smoothstep(1.5, 5.5, dOuter)) * (1.0 - seamEdge);
    outR += vec3<f32>(0.75, 0.89, 1.0) * outerRim * 0.40;

    col = outR;
    alpha = clamp(0.78 + seamEdge * 0.20 + spec * 0.22, 0.0, 1.0);
  }

  let markAlpha = clamp(alpha, 0.0, 1.0);
  let markRgb = clamp(col, vec3<f32>(0.0), vec3<f32>(1.0));
  return vec4<f32>(markRgb * markAlpha, markAlpha);
}
`;

export async function createVgpuOpticalSurface({
  canvas,
  wgsl,
  label,
  onLost,
}: {
  readonly canvas: HTMLCanvasElement;
  readonly wgsl: string;
  readonly label: string;
  readonly onLost?: () => void;
}): Promise<VgpuSurfaceRenderer | null> {
  const shared = await acquireSharedDevice();
  if (!shared) {
    return null;
  }

  const context = canvas.getContext("webgpu");
  if (!context) {
    return null;
  }

  let disposed = false;
  let uniformBuffer: Buffer | null = null;
  const lostHandler = () => {
    disposed = true;
    onLost?.();
  };
  shared.lossListeners.add(lostHandler);

  try {
    context.configure({
      device: shared.device.gpu,
      format: shared.format,
      alphaMode: "premultiplied",
    });

    const shader = shared.device.createShader(wgsl);
    const bindGroupLayout = createBindGroupLayout(shared.device, {
      label: `${label}-bgl`,
      entries: [bind.uniform(0, ["fragment"])],
    });
    const pipelineLayout = createPipelineLayout(shared.device, {
      label: `${label}-pl`,
      bindGroups: [bindGroupLayout],
    });

    uniformBuffer = shared.device.createBuffer({
      label: `${label}-uniforms`,
      size: 32,
      usage: ["uniform", "copy_dst"],
    });

    const bindGroup = createBindGroup(shared.device, {
      label: `${label}-bg`,
      layout: bindGroupLayout,
      entries: [bind.resource(0, uniformBuffer)],
    });

    const pipeline = shared.device.gpu.createRenderPipeline({
      label: `${label}-pipeline`,
      layout: pipelineLayout,
      vertex: {
        module: shader.gpu,
        entryPoint: "vs_main",
      },
      fragment: {
        module: shader.gpu,
        entryPoint: "fs_main",
        targets: [
          {
            format: shared.format,
          },
        ],
      },
      primitive: {
        topology: "triangle-list",
      },
    });

    const uniformData = new Float32Array(8);

    return {
      render(frame) {
        if (disposed || !uniformBuffer) {
          return false;
        }
        try {
          uniformData[0] = frame.width;
          uniformData[1] = frame.height;
          uniformData[2] = frame.time;
          uniformData[3] = frame.progress;
          uniformData[4] = frame.pointerX;
          uniformData[5] = frame.pointerY;
          uniformData[6] = frame.dark;
          uniformData[7] = frame.sweep;
          uniformBuffer.write(uniformData);

          const textureView = context.getCurrentTexture().createView();
          const encoder = shared.device.gpu.createCommandEncoder();
          const pass = encoder.beginRenderPass({
            colorAttachments: [
              {
                view: textureView,
                clearValue: { r: 0, g: 0, b: 0, a: 0 },
                loadOp: "clear",
                storeOp: "store",
              },
            ],
          });
          pass.setPipeline(pipeline);
          pass.setBindGroup(0, bindGroup);
          pass.draw(3);
          pass.end();
          shared.device.queue.gpu.submit([encoder.finish()]);
          return true;
        } catch {
          return false;
        }
      },
      dispose() {
        if (disposed) {
          return;
        }
        disposed = true;
        shared.lossListeners.delete(lostHandler);
        uniformBuffer?.dispose();
        uniformBuffer = null;
        try {
          context.unconfigure();
        } catch {
          // Ignore teardown errors when device is already lost.
        }
      },
    };
  } catch {
    shared.lossListeners.delete(lostHandler);
    uniformBuffer?.dispose();
    return null;
  }
}

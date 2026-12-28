/// <reference types="@webgpu/types" />

import {
  bind,
  createBindGroup,
  createBindGroupLayout,
  createPipelineLayout,
  type Buffer,
} from "@vgpu/core";

import { HERO_OPTICS } from "@/lib/optics/constants";
import { GRAIN_KIND_SIGNAL, type GrainField } from "@/lib/optics/hero-particles";
import { keepOutMask, type HeroSceneGeometry } from "@/lib/optics/hero-scene";
import { HERO_GRAIN_WGSL, HERO_PANES_WGSL, HERO_RECEIVER_WGSL } from "@/lib/optics/hero-wgsl";
import { acquireSharedDevice } from "@/lib/optics/vgpu-engine";

export type HeroVgpuRenderer = {
  render(params: {
    readonly scene: HeroSceneGeometry;
    readonly field: GrainField;
    readonly dark: boolean;
    readonly showParticles: boolean;
    readonly settleProgress: number;
    readonly backingWidth: number;
    readonly backingHeight: number;
  }): boolean;
  dispose(): void;
};

const FLOATS_PER_INSTANCE = 8; // posSize(4) + colorAlpha(4)
const UNIFORM_FLOATS = 32; // 128 bytes (exact 16-byte aligned HeroUniforms layout)

function clamp01(v: number): number {
  return Math.min(1, Math.max(0, v));
}

function smoothstep(edge0: number, edge1: number, x: number): number {
  const t = clamp01((x - edge0) / Math.max(1e-6, edge1 - edge0));
  return t * t * (3 - 2 * t);
}

function darkBeamIllumination(x: number, y: number, scene: HeroSceneGeometry): number {
  const originX = scene.rightPane.cx - scene.rightPane.halfW * 0.75;
  const originY = scene.phoneCenterY - 110;
  const bx = -0.66;
  const by = 0.75;
  const dx = x - originX;
  const dy = y - originY;
  const along = dx * bx + dy * by;
  const perp = Math.abs(dx * -by + dy * bx);
  const beamWidth = 94 + Math.max(0, along) * 0.28;
  const inCone =
    (1 - smoothstep(beamWidth * 0.3, beamWidth * 1.45, perp)) *
    smoothstep(-180, 60, along) *
    (1 - smoothstep(420, 860, along));
  const seamNear = 1 - smoothstep(60, 340, Math.abs(x - scene.seamCenterX));
  const heightGate = 1 - smoothstep(scene.phoneCenterY + 250, scene.phoneCenterY + 380, y);
  return clamp01((inCone * 0.96 + seamNear * 0.28) * heightGate);
}

export async function createHeroVgpuRenderer({
  canvas,
  maxInstances = HERO_OPTICS.desktopParticleCount,
  onLost,
}: {
  readonly canvas: HTMLCanvasElement;
  readonly maxInstances?: number;
  readonly onLost?: () => void;
}): Promise<HeroVgpuRenderer | null> {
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
  let instanceBuffer: GPUBuffer | null = null;
  let offscreenTex: GPUTexture | null = null;
  let offscreenView: GPUTextureView | null = null;
  let panesBindGroup: GPUBindGroup | null = null;
  let offscreenW = 0;
  let offscreenH = 0;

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

    const gpu = shared.device.gpu;
    const offscreenFormat: GPUTextureFormat = "rgba8unorm";

    const receiverShader = shared.device.createShader(HERO_RECEIVER_WGSL);
    const grainShader = shared.device.createShader(HERO_GRAIN_WGSL);
    const panesShader = shared.device.createShader(HERO_PANES_WGSL);

    const uniformLayout = createBindGroupLayout(shared.device, {
      label: "vetro-hero-uniform-bgl",
      entries: [bind.uniform(0, ["vertex", "fragment"])],
    });
    const panesLayout = gpu.createBindGroupLayout({
      label: "vetro-hero-panes-bgl",
      entries: [
        { binding: 0, visibility: GPUShaderStage.FRAGMENT, buffer: { type: "uniform" } },
        { binding: 1, visibility: GPUShaderStage.FRAGMENT, sampler: { type: "filtering" } },
        { binding: 2, visibility: GPUShaderStage.FRAGMENT, texture: { sampleType: "float" } },
      ],
    });

    uniformBuffer = shared.device.createBuffer({
      label: "vetro-hero-uniforms",
      size: UNIFORM_FLOATS * 4,
      usage: ["uniform", "copy_dst"],
    });

    const uniformBindGroup = createBindGroup(shared.device, {
      label: "vetro-hero-uniform-bg",
      layout: uniformLayout,
      entries: [bind.resource(0, uniformBuffer)],
    });

    const sampler = gpu.createSampler({
      magFilter: "linear",
      minFilter: "linear",
      addressModeU: "clamp-to-edge",
      addressModeV: "clamp-to-edge",
    });

    const receiverPipeline = await gpu.createRenderPipelineAsync({
      label: "vetro-hero-receiver-pipeline",
      layout: createPipelineLayout(shared.device, {
        label: "vetro-hero-receiver-pl",
        bindGroups: [uniformLayout],
      }),
      vertex: { module: receiverShader.gpu, entryPoint: "vs_main" },
      fragment: {
        module: receiverShader.gpu,
        entryPoint: "fs_main",
        targets: [{ format: offscreenFormat }],
      },
      primitive: { topology: "triangle-list" },
    });

    const grainPipeline = await gpu.createRenderPipelineAsync({
      label: "vetro-hero-grain-pipeline",
      layout: createPipelineLayout(shared.device, {
        label: "vetro-hero-grain-pl",
        bindGroups: [uniformLayout],
      }),
      vertex: {
        module: grainShader.gpu,
        entryPoint: "vs_main",
        buffers: [
          {
            arrayStride: FLOATS_PER_INSTANCE * 4,
            stepMode: "instance",
            attributes: [
              { shaderLocation: 0, offset: 0, format: "float32x4" },
              { shaderLocation: 1, offset: 16, format: "float32x4" },
            ],
          },
        ],
      },
      fragment: {
        module: grainShader.gpu,
        entryPoint: "fs_main",
        targets: [
          {
            format: offscreenFormat,
            blend: {
              color: { srcFactor: "one", dstFactor: "one-minus-src-alpha", operation: "add" },
              alpha: { srcFactor: "one", dstFactor: "one-minus-src-alpha", operation: "add" },
            },
          },
        ],
      },
      primitive: { topology: "triangle-list" },
    });

    const panesPipeline = await gpu.createRenderPipelineAsync({
      label: "vetro-hero-panes-pipeline",
      layout: gpu.createPipelineLayout({
        label: "vetro-hero-panes-pl",
        bindGroupLayouts: [panesLayout],
      }),
      vertex: { module: panesShader.gpu, entryPoint: "vs_main" },
      fragment: {
        module: panesShader.gpu,
        entryPoint: "fs_main",
        targets: [{ format: shared.format }],
      },
      primitive: { topology: "triangle-list" },
    });

    const safeCap = Math.max(64, maxInstances);
    instanceBuffer = gpu.createBuffer({
      label: "vetro-hero-grain-instances",
      size: safeCap * FLOATS_PER_INSTANCE * 4,
      usage: GPUBufferUsage.VERTEX | GPUBufferUsage.COPY_DST,
    });

    const uniformData = new Float32Array(UNIFORM_FLOATS);
    const instanceData = new Float32Array(safeCap * FLOATS_PER_INSTANCE);

    const ensureOffscreen = (w: number, h: number) => {
      if (offscreenTex && offscreenW === w && offscreenH === h) {
        return;
      }
      offscreenTex?.destroy();
      offscreenW = w;
      offscreenH = h;
      offscreenTex = gpu.createTexture({
        label: "vetro-hero-offscreen-scene",
        size: [w, h, 1],
        format: offscreenFormat,
        usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING,
      });
      offscreenView = offscreenTex.createView();
      if (uniformBuffer) {
        panesBindGroup = gpu.createBindGroup({
          label: "vetro-hero-panes-bg",
          layout: panesLayout,
          entries: [
            { binding: 0, resource: { buffer: uniformBuffer.gpu } },
            { binding: 1, resource: sampler },
            { binding: 2, resource: offscreenView },
          ],
        });
      }
    };

    return {
      render({ scene, field, dark, showParticles, settleProgress, backingWidth, backingHeight }) {
        if (disposed || !uniformBuffer || !instanceBuffer) {
          return false;
        }
        try {
          const w = Math.max(1, backingWidth);
          const h = Math.max(1, backingHeight);
          ensureOffscreen(w, h);
          if (!offscreenView || !panesBindGroup) {
            return false;
          }

          const { leftPane, rightPane } = scene;
          uniformData[0] = scene.width;
          uniformData[1] = scene.height;
          uniformData[2] = scene.lightX;
          uniformData[3] = scene.lightY;
          uniformData[4] = leftPane.cx;
          uniformData[5] = leftPane.cy;
          uniformData[6] = leftPane.halfW;
          uniformData[7] = leftPane.halfH;
          uniformData[8] = leftPane.wallShiftX;
          uniformData[9] = leftPane.wallShiftY;
          uniformData[10] = leftPane.shadowShiftX;
          uniformData[11] = leftPane.shadowShiftY;
          uniformData[12] = rightPane.cx;
          uniformData[13] = rightPane.cy;
          uniformData[14] = rightPane.halfW;
          uniformData[15] = rightPane.halfH;
          uniformData[16] = rightPane.wallShiftX;
          uniformData[17] = rightPane.wallShiftY;
          uniformData[18] = rightPane.shadowShiftX;
          uniformData[19] = rightPane.shadowShiftY;
          uniformData[20] = scene.phoneCenterX;
          uniformData[21] = scene.phoneCenterY;
          uniformData[22] = scene.foldFraction;
          uniformData[23] = leftPane.shadowPenumbraPx;
          uniformData[24] = leftPane.cornerRadius;
          uniformData[25] = rightPane.cornerRadius;
          uniformData[26] = rightPane.bevelPx;
          uniformData[27] = HERO_OPTICS.refractionShiftPx * (rightPane.thicknessPx / 38);
          uniformData[28] = dark ? 1 : 0;
          uniformData[29] = settleProgress;
          uniformData[30] = scene.foldFraction;
          uniformData[31] = rightPane.shadowPenumbraPx;
          uniformBuffer.write(uniformData);

          let visibleCount = 0;
          if (showParticles) {
            const limit = Math.min(field.count, safeCap);
            for (let i = 0; i < limit; i += 1) {
              const gx = field.x[i] ?? 0;
              const gy = field.y[i] ?? 0;
              const clear = keepOutMask(gx, gy, scene);
              if (clear <= 0.02) {
                continue;
              }
              const dia = field.diameter[i] ?? 0.9;
              const depth = field.depth[i] ?? 0.6;
              const isSignal = (field.kind[i] ?? 0) === GRAIN_KIND_SIGNAL;
              const copper = field.copperEnergy[i] ?? 0;

              let alpha: number;
              if (dark) {
                const beam = darkBeamIllumination(gx, gy, scene);
                if (beam <= 0.04 && !isSignal) {
                  continue;
                }
                alpha = (0.24 + depth * 0.54) * Math.max(beam, isSignal ? 0.44 : 0) * clear;
              } else {
                alpha = (0.24 + depth * 0.48) * clear;
              }
              if (alpha <= 0.02) {
                continue;
              }

              let r = 0.15;
              let g = 0.16;
              let b = 0.19;
              if (copper > 0.04 && isSignal) {
                r = dark ? 1.0 : 0.725;
                g = dark ? 0.663 : 0.314;
                b = dark ? 0.369 : 0.059;
              } else if (isSignal) {
                r = dark ? 0.749 : 0.184;
                g = dark ? 0.894 : 0.435;
                b = dark ? 1.0 : 0.894;
              } else if (dark) {
                r = 0.82;
                g = 0.89;
                b = 0.99;
              }

              const speed = Math.hypot(field.vx[i] ?? 0, field.vy[i] ?? 0);
              const base = visibleCount * FLOATS_PER_INSTANCE;
              instanceData[base] = gx;
              instanceData[base + 1] = gy;
              instanceData[base + 2] = Math.max(0.5, dia * 0.5);
              instanceData[base + 3] = isSignal ? Math.min(2.8, 1.5 + speed * 0.01) : 1.0;
              instanceData[base + 4] = r;
              instanceData[base + 5] = g;
              instanceData[base + 6] = b;
              instanceData[base + 7] = Math.min(0.95, alpha);
              visibleCount += 1;
            }
            if (visibleCount > 0) {
              gpu.queue.writeBuffer(
                instanceBuffer,
                0,
                instanceData.buffer,
                0,
                visibleCount * FLOATS_PER_INSTANCE * 4,
              );
            }
          }

          const swapView = context.getCurrentTexture().createView();
          const encoder = gpu.createCommandEncoder();

          // Pass 1 & Pass 2: Render receiving table + shadows + instanced micro-grains into offscreen sceneTex
          const offPass = encoder.beginRenderPass({
            colorAttachments: [
              {
                view: offscreenView,
                clearValue: { r: 0, g: 0, b: 0, a: 1 },
                loadOp: "clear",
                storeOp: "store",
              },
            ],
          });
          offPass.setPipeline(receiverPipeline);
          offPass.setBindGroup(0, uniformBindGroup);
          offPass.draw(3);

          if (visibleCount > 0) {
            offPass.setPipeline(grainPipeline);
            offPass.setBindGroup(0, uniformBindGroup);
            offPass.setVertexBuffer(0, instanceBuffer);
            offPass.draw(6, visibleCount);
          }
          offPass.end();

          // Pass 3: Composite sceneTex + solid Mac pane + Snell-refracted Client optical glass pane
          const finalPass = encoder.beginRenderPass({
            colorAttachments: [
              {
                view: swapView,
                clearValue: { r: 0, g: 0, b: 0, a: 0 },
                loadOp: "clear",
                storeOp: "store",
              },
            ],
          });
          finalPass.setPipeline(panesPipeline);
          finalPass.setBindGroup(0, panesBindGroup);
          finalPass.draw(3);
          finalPass.end();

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
        offscreenTex?.destroy();
        offscreenTex = null;
        offscreenView = null;
        panesBindGroup = null;
        instanceBuffer?.destroy();
        instanceBuffer = null;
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
    instanceBuffer?.destroy();
    uniformBuffer?.dispose();
    return null;
  }
}

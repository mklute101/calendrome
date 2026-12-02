/**
 * The share card: one Wrapped card as a 1080x1920 PNG, drawn on a
 * Canvas 2D and handed to the browser as a download. No library, no
 * network, nothing leaves the machine. `shareSpec` (in
 * `wrapped-share-spec.ts`) is the pure half; this file is the DOM half.
 */
import type { ShareSpec } from './wrapped-share-spec';

export interface ShareColors {
  bg: string;
  surface: string;
  text: string;
  muted: string;
  accent: string;
}

/** Greedy word wrap with `measureText`. */
function wrap(ctx: CanvasRenderingContext2D, text: string, maxWidth: number): string[] {
  const words = text.split(/\s+/).filter(Boolean);
  const lines: string[] = [];
  let line = '';
  for (const w of words) {
    const probe = line ? `${line} ${w}` : w;
    if (ctx.measureText(probe).width <= maxWidth || !line) line = probe;
    else {
      lines.push(line);
      line = w;
    }
  }
  if (line) lines.push(line);
  return lines;
}

export async function renderSharePng(spec: ShareSpec, colors: ShareColors): Promise<Blob> {
  const W = 1080;
  const H = 1920;
  const canvas = document.createElement('canvas');
  canvas.width = W;
  canvas.height = H;
  const ctx = canvas.getContext('2d');
  if (!ctx) throw new Error('canvas unavailable');
  if ('fonts' in document) await document.fonts.ready;
  const sans = 'ui-sans-serif, system-ui, -apple-system, "Segoe UI", Helvetica, Arial, sans-serif';

  // Ground + a soft accent wash.
  ctx.fillStyle = colors.bg;
  ctx.fillRect(0, 0, W, H);
  const grad = ctx.createLinearGradient(0, 0, W, H);
  grad.addColorStop(0, colors.accent);
  grad.addColorStop(1, colors.bg);
  ctx.globalAlpha = 0.22;
  ctx.fillStyle = grad;
  ctx.fillRect(0, 0, W, H);
  ctx.globalAlpha = 1;

  const pad = 96;
  let y = 180;
  ctx.fillStyle = colors.muted;
  ctx.font = `600 34px ${sans}`;
  ctx.fillText(spec.title.toUpperCase(), pad, y);
  y += 140;
  ctx.fillStyle = colors.accent;
  ctx.font = `700 40px ${sans}`;
  ctx.fillText(spec.kicker, pad, y);
  y += 60;

  ctx.fillStyle = colors.text;
  let size = 112;
  let lines: string[];
  do {
    ctx.font = `800 ${size}px ${sans}`;
    lines = wrap(ctx, spec.headline, W - pad * 2);
    size -= 8;
  } while (lines.length > 3 && size > 56);
  for (const l of lines) {
    y += size * 1.12;
    ctx.fillText(l, pad, y);
  }
  y += 70;

  if (spec.bars && spec.bars.length) {
    const max = Math.max(...spec.bars, 1);
    const gap = 6;
    const barW = Math.max(4, (W - pad * 2 - gap * (spec.bars.length - 1)) / spec.bars.length);
    const chartH = 260;
    ctx.fillStyle = colors.accent;
    spec.bars.forEach((v, i) => {
      const h = Math.max(v > 0 ? 6 : 0, (v / max) * chartH);
      ctx.fillRect(pad + i * (barW + gap), y + chartH - h, barW, h);
    });
    y += chartH + 70;
  }

  ctx.fillStyle = colors.text;
  ctx.font = `500 42px ${sans}`;
  for (const l of wrap(ctx, spec.body, W - pad * 2)) {
    y += 58;
    ctx.fillText(l, pad, y);
  }
  if (spec.footnote) {
    y += 40;
    ctx.fillStyle = colors.muted;
    ctx.font = `400 32px ${sans}`;
    for (const l of wrap(ctx, spec.footnote, W - pad * 2)) {
      y += 44;
      ctx.fillText(l, pad, y);
    }
  }

  ctx.fillStyle = colors.muted;
  ctx.font = `600 32px ${sans}`;
  ctx.fillText(spec.footer, pad, H - 120);

  return new Promise<Blob>((resolve, reject) => {
    canvas.toBlob((blob) => (blob ? resolve(blob) : reject(new Error('toBlob failed'))), 'image/png');
  });
}

/** Read the live theme tokens so the PNG matches light or dark mode. */
export function themeColors(): ShareColors {
  const s = getComputedStyle(document.documentElement);
  const v = (name: string, fallback: string) => s.getPropertyValue(name).trim() || fallback;
  return {
    bg: v('--bg', '#e9ecf0'),
    surface: v('--surface', '#ffffff'),
    text: v('--text', '#1d2126'),
    muted: v('--text-muted', '#6e7681'),
    accent: v('--accent', '#4c5fd5'),
  };
}

export function downloadBlob(blob: Blob, filename: string): void {
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

/** SVG paths for the console mock-up's charts: values 0..100 drawn over a w x h box (y grows downwards). */
export function sparkPaths(values: number[], w: number, h: number, pad = 2): { line: string; area: string } {
  const max = Math.max(100, ...values);
  const step = values.length > 1 ? w / (values.length - 1) : w;
  const pts = values.map((v, i) => `${(i * step).toFixed(1)},${(pad + (h - 2 * pad) * (1 - v / max)).toFixed(1)}`);
  const line = `M${pts.join(' L')}`;
  return { line, area: `${line} L${w},${h} L0,${h} Z` };
}

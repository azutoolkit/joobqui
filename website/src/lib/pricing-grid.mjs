// Grid classes for N pricing cards: a column count is used only where it divides N, so there is never an empty column or a
// card alone on a row, and the highlighted card is lifted only where every card shares one row. Class names are written out
// in full so Tailwind finds them.
const STEPS = [
  { columns: 2, grid: 'md:grid-cols-2', lift: 'md:-translate-y-3' },
  { columns: 3, grid: 'lg:grid-cols-3', lift: 'lg:-translate-y-3' },
  { columns: 4, grid: 'xl:grid-cols-4', lift: 'xl:-translate-y-3' },
];

export function pricingGrid(count) {
  const fits = STEPS.filter(({ columns }) => count % columns === 0);
  return {
    grid: ['grid-cols-1', ...fits.map(({ grid }) => grid)].join(' '),
    lift: fits.find(({ columns }) => columns === count)?.lift ?? '',
  };
}

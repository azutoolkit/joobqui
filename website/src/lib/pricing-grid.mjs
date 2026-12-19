// Grid classes for N pricing cards: a column count is used only where it divides N, so there is never an empty column or a
// card alone on a row. No card is raised above the others: the cards are equals, and the primary button marks the next step.
// Class names are written out in full so Tailwind finds them.
const STEPS = [
  { columns: 2, grid: 'md:grid-cols-2' },
  { columns: 3, grid: 'lg:grid-cols-3' },
  { columns: 4, grid: 'xl:grid-cols-4' },
];

export function pricingGrid(count) {
  const fits = STEPS.filter(({ columns }) => count % columns === 0);
  return { grid: ['grid-cols-1', ...fits.map(({ grid }) => grid)].join(' ') };
}

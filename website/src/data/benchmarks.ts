// The measured figures the home page prints. Each is a cell of the published benchmarks page
// (docs/site/operate/scale/benchmarks.md, the "One server instance" table), and tests/benchmarks.test.mjs fails when
// one of them is no longer what that page says. Add a figure only with its row there and a check in that test.
import catalog from './catalog.generated.mjs';
import { pricingFacts } from '../lib/pricing-facts.mjs';

const { pro } = pricingFacts(catalog);

export interface Figure {
  id: string;
  label: string;
  value: string;
  unit: string;
  /** What was measured: the row of the table, in words. */
  conditions: string;
}

export const figures: Figure[] = [
  { id: 'crystal-drain', label: 'Throughput', value: '14,213', unit: 'jobs/s', conditions: 'Crystal workers, 4 processes, straight on Redis.' },
  { id: 'gateway-drain', label: 'Through the SDK gateway', value: '5,595', unit: 'jobs/s', conditions: 'Go workers, 4 processes, one server instance.' },
  { id: 'gateway-p99', label: 'End-to-end p99', value: '8–15', unit: 'ms', conditions: 'From the enqueue call to job.completed, through the gateway.' },
];

/** The fourth cell: what a licence is counted in (catalog/pricing.json through pricing-facts.mjs). */
export const licenceFigure: Figure = {
  id: 'licence',
  label: 'Licence',
  value: pro.yearly,
  unit: '/ year',
  conditions: 'Per deployment. Workers, accounts and jobs are not counted.',
};

/** Under the strip: the conditions every figure shares, and where the rest of the table is. */
export const benchmarkNote = 'One shared 4-core container ran the server, Redis, PostgreSQL, producers and workers; no-op handlers; median of 3 runs.';
export const methodology = { label: 'View benchmark methodology', href: '/docs/operate/scale/benchmarks.html' };

export const figure = (id: string): Figure => {
  const found = figures.find((f) => f.id === id);
  if (!found) throw new Error(`benchmarks: no figure ${id}`);
  return found;
};

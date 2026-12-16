// The languages JoobQ workers are written in. The one list the site counts from: the tiles, the JoobQ pricing card, the
// install tabs and every "N languages" in the copy read it, so adding a language is one entry here plus its install
// tab in sdks.ts.
// - Crystal: the joobq / joobq_pro shards, straight on Redis.
// - The others: the SDKs in joobqui's sdks/<lang>/ (SdkGenerator::LANGUAGES), which talk to the SDK gateway of a
//   self-hosted JoobQUI server (/api/v1/sdk).
// `workflows: false` marks an SDK that runs jobs only (none today: Elixir's sdks/elixir/README.md covers
// schedules, batches, rate limits and workflows). No file here imports another data file: site.config.ts reads this one.

export interface Language {
  /** The install tab's id (sdks.ts). */
  id: string;
  label: string;
  /** A plain monogram, kept for the small chips that have no room for a logo. */
  mark: string;
  /** The language's logo: public/lang-icons/<icon>.svg (Devicon's original-colour set; logos belong to their owners). */
  icon: string;
  /** Runs on the JoobQ shards, without the gateway. */
  native?: boolean;
  /** Shown with a "new" tag. */
  isNew?: boolean;
  /** Whether the SDK can write workflows, batches and schedules, not only jobs. */
  workflows: boolean;
}

export const languages: Language[] = [
  { id: 'crystal', label: 'Crystal', mark: 'Cr', icon: 'crystal', native: true, workflows: true },
  { id: 'python', label: 'Python', mark: 'Py', icon: 'python', workflows: true },
  { id: 'typescript', label: 'TypeScript', mark: 'TS', icon: 'typescript', workflows: true },
  { id: 'ruby', label: 'Ruby', mark: 'Rb', icon: 'ruby', workflows: true },
  { id: 'go', label: 'Go', mark: 'Go', icon: 'go', workflows: true },
  { id: 'rust', label: 'Rust', mark: 'Rs', icon: 'rust', workflows: true },
  { id: 'java', label: 'Java', mark: 'Jv', icon: 'java', workflows: true },
  { id: 'php', label: 'PHP', mark: 'Php', icon: 'php', workflows: true },
  { id: 'dotnet', label: '.NET', mark: '.N', icon: 'dotnet', workflows: true },
  { id: 'elixir', label: 'Elixir', mark: 'Ex', icon: 'elixir', isNew: true, workflows: true },
];

export const sdkLanguages = languages.filter((language) => !language.native);

const WORDS = ['zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', 'eleven', 'twelve'];
const word = (n: number): string => WORDS[n] ?? String(n);
const capital = (text: string): string => text.charAt(0).toUpperCase() + text.slice(1);

/** "a, b and c" (or "a, b or c"). */
export const listOf = (items: string[], last: 'and' | 'or' = 'and'): string =>
  items.length < 2 ? items.join('') : `${items.slice(0, -1).join(', ')} ${last} ${items[items.length - 1]}`;

export const languageCount = {
  /** Every language, Crystal included. */
  total: languages.length,
  totalWord: word(languages.length),
  TotalWord: capital(word(languages.length)),
  /** The languages that use an SDK and the gateway. */
  sdks: sdkLanguages.length,
};

/** "Python, TypeScript, ... and Elixir". */
export const sdkNames = listOf(sdkLanguages.map((language) => language.label));
export const sdkNamesOr = listOf(sdkLanguages.map((language) => language.label), 'or');
/** "Python · TypeScript · ...", for mono lines. */
export const sdkNamesDotted = sdkLanguages.map((language) => language.label).join(' · ');

/** The SDKs that run jobs only, e.g. "Elixir"; empty when every SDK writes workflows. */
export const jobsOnlySdks = listOf(sdkLanguages.filter((language) => !language.workflows).map((language) => language.label));
/** A sentence to put after a claim about SDK workflows, batches or schedules; empty when it does not apply. */
export const jobsOnlyNote = jobsOnlySdks ? `The ${jobsOnlySdks} SDK runs jobs today; workflows, batches and schedules come in a later release.` : '';

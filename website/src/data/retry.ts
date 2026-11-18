// How the site words a JoobQ retry, for the JoobQ release JoobQUI is built on (shard.lock): see retryWording in
// src/lib/versions.mjs. The copy changes with the pin, not by an edit here.
import { repositoryVersions, retryWording } from '../lib/versions.mjs';

export const retry = retryWording(repositoryVersions.core) as { noun: string; Adjective: string };

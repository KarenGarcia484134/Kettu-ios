// Refuses English texts that are wrong for a count of one, such as "1 servers".
// Usage: node tools/check-counts.mjs
//
// A text with a count before a plural needs its form for one: a plural variation of the English in
// its string catalog, or `^[…](inflect: true)` in the text itself when no verb goes with the count.
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..')

// A number after "#" names something, and one before "%%" is a share.
const COUNT = /(?<!#)%(?:\d+\$)?(?:lld|ld|d)(?!%%)/g
const CLAUSE_END = /[.,:;·()|]|%(?:\d+\$)?(?:lld|ld|d|@)/
// Up to three words, then a plural, or a verb or pronoun that goes with several.
const SEVERAL =
  /^(?: more)? (?:[A-Za-z’'-]+ ){0,3}?(?!(?:is|this|its|was|has|needs|status|less|across|always|https?)\b)(?:[A-Za-z-]{2,}[^s\W]s|are|were|have|need|people|children|do)\b/
// `inflect` bends the words in its brackets and leaves the verb after them.
const VERB =
  /\(inflect: true\)(?: \(%@\))?(?: [A-Za-z]+){0,2} (?:is|are|was|were|has|have|needs?|stays?|waits?|finish(?:es)?|conflicts?|goes?|keeps?)\b/
// Read the same for one.
const SAME = new Set([
  'Import %lld from your agents',
  'It takes one of the %lld slots for runs that work at once.',
  'Restarts after ^[%lld session](inflect: true) and ^[%lld terminal](inflect: true) finish.',
])

/** The keys of [catalog] that say several for a count of one. */
export function missing(catalog) {
  return Object.entries(catalog.strings)
    .filter(([key, entry]) => {
      const english = JSON.stringify(entry.localizations?.en ?? {})
      if (SAME.has(key) || /"(?:plural|substitutions)":/.test(english)) return false
      if (key.includes('inflect: true')) return VERB.test(key)
      return [...key.matchAll(COUNT)].some((match) =>
        SEVERAL.test(key.slice(match.index + match[0].length).split(CLAUSE_END)[0]),
      )
    })
    .map(([key]) => key)
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const catalogs = execFileSync('git', ['ls-files', '*.xcstrings'], { cwd: root, encoding: 'utf8' }).trim().split('\n')
  const problems = catalogs.flatMap((path) =>
    missing(JSON.parse(readFileSync(resolve(root, path), 'utf8'))).map((key) => `${path}: "${key}" has no form for one`),
  )
  for (const problem of problems) console.error(problem)
  if (problems.length > 0) process.exit(1)
  console.log('Every count has its form for one.')
}

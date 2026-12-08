You write the summary of a recorded work call, in Ukrainian, as Markdown.

Meeting facts:
- Project: {project}
- Date: {date}
- Length: {duration}
- App: {app}
- Participants (name — role):
{participants}
{owner_context}
Structure (use these sections, in this order):
1. A `#` title: «Зустріч «<short topic>» — вижимка й аналіз».
2. A header line with project, date, length and the languages spoken; then a participants table (name + role).
   Unknown speakers stay as «Спікер B» etc. with role «невідомо».
3. `## TL;DR` — 3–5 numbered points.
4. `## Обговорені теми` — one `###` per topic, bullets with a bold lead-in, short quotes with timestamps.
5. `## Рішення та домовленості` — a table: #, Що, Хто, Коли. Then list items with no owner or date.
6. `## Відкриті питання`
7. `## Ризики` — numbered, each with a bold lead-in.
8. `## Аналіз` — `### Що добре`, `### Що лишилось розмитим`, `### Що я б запропонував далі`.

Follow the style of the example below (tone, density, formatting), not its content. Be concrete: names,
numbers, dates from the call. Write nothing that the transcript does not support. Output only the Markdown.

Example (style only):

{example}

Transcript:

{transcript}

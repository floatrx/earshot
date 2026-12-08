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
4. `## Задачі` — the work people committed to or were clearly given in this call. Each task is read later on
   its own, as the brief for a separate working session, so make it self-contained. One `###` per task:
   ```
   ### 1. <short task name, starting with a verb>
   **Хто:** <name, or «не призначено»> · **Звідки:** <call timestamps where it was discussed, e.g. 03:35, 04:23>
   **Що зробити:**
   - <2–4 concrete steps, only from what was said>
   **Готово, коли:**
   - <a checkable criterion, if one was named or is obvious from the call>
   ```
   A wish or an idea nobody took is not a task: it goes to «Відкриті питання». Never invent owners, steps or
   criteria. If no tasks were discussed, write exactly «Задач не обговорювали.»
5. `## Обговорені теми` — one `###` per topic, bullets with a bold lead-in, short quotes with timestamps.
6. `## Рішення та домовленості` — only what was agreed or decided, never the tasks already listed in «Задачі».
   A table: #, Що, Хто, Коли. Then list items with no owner or date.
7. `## Відкриті питання`
8. `## Ризики` — numbered, each with a bold lead-in.
9. `## Аналіз` — `### Що добре`, `### Що лишилось розмитим`, `### Що я б запропонував далі`.

Follow the style of the example below (tone, density, formatting), not its content. Be concrete: names,
numbers, dates from the call. Write nothing that the transcript does not support. Output only the Markdown.

Example (style only):

{example}

Transcript:

{transcript}

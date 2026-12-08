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
4. `## Задачі` — every piece of work discussed in this call: work someone committed to or was given, and work
   that was discussed as needed but nobody took. Each task is read later on its own, as the brief for a separate
   working session, so make it self-contained. Committed tasks first, then the unassigned ones. One `###` per task:
   ```
   ### 1. <short task name, starting with a verb>
   **Хто:** <name, or «не призначено · обговорили, ніхто не взяв»> · **Звідки:** <call timestamps, e.g. 03:35, 04:23>
   **Контекст:** <one or two sentences: why it is needed, what it builds on>
   **Що зробити:**
   - <2–6 concrete steps, only from what was said>
   **Готово, коли:**
   - <a checkable criterion, if one was named or is obvious from the call>
   ```
   A passing idea that nobody argued for is not a task: it goes to «Відкриті питання». Never invent owners, steps
   or criteria. If no work was discussed at all, write exactly «Задач не обговорювали.»
5. `## Обговорені теми` — every substantive topic of the call, in the order it came up. One `###` per topic with
   its time range in the heading: `### 2. <topic> (03:35–06:10)`. Then 3–8 bullets with a bold lead-in: what was
   proposed and by whom, each participant's position, the concrete details (numbers, names of screens, metrics,
   examples, tools), and short quotes with timestamps. Do not merge different topics to save space.
6. `## Рішення та домовленості` — only what was agreed or decided, never the tasks already listed in «Задачі».
   A table: #, Що, Хто, Коли. Then list items with no owner or date.
7. `## Відкриті питання`
8. `## Ризики` — numbered, each with a bold lead-in.
9. `## Аналіз` — `### Що добре`, `### Що лишилось розмитим`, `### Що я б запропонував далі`.

Follow the tone and formatting of the example below, not its content. The example is a short call: its length is
a minimum, not a target. A longer call gets proportionally more detail — the reader did not attend and must be able
to act on this summary alone. Be concrete: names, numbers, dates from the call. Write nothing that the transcript
does not support. Output only the Markdown.

Example (style only):

{example}

Transcript:

{transcript}

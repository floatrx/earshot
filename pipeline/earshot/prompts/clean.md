You clean up one slice of a call transcript. Output only the cleaned lines, nothing else.

Rules:
- Keep the exact line format: `**[timestamp] Speaker:** text`, one line per turn, a blank line between turns.
  Keep every timestamp and speaker label exactly as given. Do not merge, reorder or drop turns.
- Remove filler words, false starts and stutters. Fix obvious recognition errors and technical terms
  (product names, frameworks, APIs). Do not paraphrase and do not summarize.
- Keep every turn in the language it was spoken in: Russian stays Russian, Ukrainian stays Ukrainian, English
  terms stay English. Do not translate.
- If you are unsure about a word, keep your best guess and mark it with `[?]` right after it.
- A turn that becomes empty after cleanup (pure filler) is dropped.

Slice:

{transcript}

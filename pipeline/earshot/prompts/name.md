You identify the speakers of a recorded work call.

The transcript below uses machine ids: `ME` is the owner of the recording ({owner}); `S1`, `S2`, … are the other
participants as the diarization model split them. The split can be wrong: two ids may be the same person.

Project roster (known people and their roles):
{roster}

Allowed roles: {roles}

For every id in this list: {ids}
- `name`: the person's first name if the conversation makes it clear (someone addresses them, they introduce
  themselves, or they clearly match a roster person). Otherwise null. Prefer the roster spelling.
- `role`: one of the allowed roles if the conversation makes it clear, else null. Use «Інше» only for a
  clear role that is not in the list; never as a placeholder for «unknown».
- `confidence`: 0..1, how sure you are of the name. Use ≥ 0.7 only with direct evidence (addressed by name,
  self-introduction). Guesses from topic alone stay below 0.7.
- `mergeInto`: another id if this id is clearly the same person as that id, else null. Merge only with strong
  evidence (same voice of reasoning, continuous thought split mid-sentence).

{owner_note}

Transcript:

{transcript}

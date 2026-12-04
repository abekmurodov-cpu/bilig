# Prep plan feed

Bilig can show a study plan (milestones, a course path, internship
applications and a weekly summary) on Home, and remind you of its deadlines.
It reads the plan from a JSON file at an address you set in
**Settings → Prep plan**. Leave the address empty and the feature stays off.

Bilig only reads the file. Something else keeps it current: a weekly
check-in that writes it to a Git branch, a script, or you by hand.

When the app opens (and when the Prep screen opens or is pulled down), it
reads the file again. If `updated` is newer than the last one it saw, it shows
the summary as a notification. Deadline reminders go off 3 days before, the
evening before (19:00) and the morning of (09:00) each open item, as long as
**Deadline reminders** is on.

## Format

```json
{
  "version": 1,
  "updated": "2026-12-06T19:55:00+05:00",
  "tracker_url": "https://claude.ai/artifact/…",
  "summary": {
    "week_ending": "2026-12-06",
    "on_track": "On track",
    "text": "Two or three sentences about the week.",
    "priorities": ["Finish Cloud Practitioner Essentials", "Send 5 applications"]
  },
  "stats": { "LeetCode": 12, "AWS courses": 2, "Hours": 9 },
  "milestones": [
    { "title": "CV v1 done", "due": "2026-12-15", "area": "Career", "status": "Not started", "notes": "" }
  ],
  "path": [
    { "phase": "1. Basics", "title": "AWS Cloud Practitioner Essentials", "due": "2026-12-15", "status": "In progress" }
  ],
  "applications": [
    { "company": "Acme", "role": "Data Engineering Intern", "deadline": "2027-01-15",
      "status": "To apply", "next_step": "Tailor CV", "link": "https://…" }
  ]
}
```

- Every field except `updated` can be left out.
- `on_track`: `Ahead`, `On track` or `Behind` get a coloured label.
- `status` of an item: `Not started`, `In progress`, `Done` or `Late`. Items
  that are `Done` get no reminders.
- `status` of an application: `To apply`, `Applied`, `Interview`, `Offer` or
  `Rejected`. Only `To apply` (or none) with a `deadline` gets reminders.
- Dates are `YYYY-MM-DD`. Anything else is shown as it is written.

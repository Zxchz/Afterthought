# Finding your way around · 23 December 2026

Why: the owner couldn't tell how to use the app after the drawer went, and couldn't find where to add apps.

## What the guidelines and similar apps say

- **Settings are for rarely changed options** that affect the whole app, because opening them interrupts what you're doing. Options for one task belong on that task's screen. [Apple: Settings](https://developer.apple.com/design/human-interface-guidelines/settings)
- **Main sections belong in a tab bar**, as few as possible, visible even when empty. Actions don't go there. [Apple: Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars)
- **Sidebars need room.** Apple suggests considering a tab bar first on iPhone and iPad. [Apple: Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars)
- **Granola** (iPhone) keeps upcoming meetings, notes, chat and settings on its home screen, with asking at the bottom. [Granola help](https://docs.granola.ai/help-center/ios/getting-started)
- **Bee** has summaries, daily recaps, suggested to-dos, memories, insights and facts about you. Its design and cross-conversation insights were praised; wrong facts, pointless to-dos and mixed-up speakers were criticised. [Engadget](https://engadget.com/2340613/bee-eclipse-review-ai-note-taker-with-room-to-improve/), [TechCrunch](https://techcrunch.com/2026/01/12/hands-on-with-bee-amazons-latest-ai-wearable)
- **Claude** opens connectors from the + menu as well as from settings, and lists connected ones apart from available ones. [Claude help](https://support.claude.com/en/articles/11176164-use-connectors-to-extend-claude-s-capabilities)

## What was wrong here

- People, past questions and saved facts are places you visit, not settings, but they sat in Settings. **Not changed yet**: the owner is choosing where they go.
- Apps showed only what was already connected. **Fixed:** Settings › Apps and the + menu open one page, with connected apps first and the ones you can add below.

## Apps offered

Each public address was probed without signing in: it answered 401 and named a sign-in service that lets new apps register. No sign-in was completed, so a service could still refuse Afterthought.

- Offered: Plaud, Calendar and Reminders, Google Calendar, Todoist, TickTick, Notion, Granola, Linear, Jira and Confluence, Zapier, or any other server by address.
- Google Calendar uses its own sign-in and wasn't probed. Plaud wasn't either.
- Left out: Asana offers no registration to new apps. ClickUp is reported to accept only approved apps.
- Apps other than Calendar and Reminders are used only when a question names them, with a cloud model that may see app context. The page says so when that isn't set up.

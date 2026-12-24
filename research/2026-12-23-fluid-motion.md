# What makes motion feel natural, and where Afterthought breaks it

23 December 2026. Research and audit only. No app code was changed.

## In one paragraph

Fluid does not mean more animation. An interface feels natural when it answers at once, when things keep their identity as they move, when they go back the way they came, and when you can change your mind halfway. Afterthought's problem is mostly missing continuity: content is replaced in a single frame, arrives late and pushes other things, or moves somewhere the eye was not looking.

## The principles

1. **Answer at once.** Any lag breaks the feeling of directness ([Designing Fluid Interfaces][fluid]). In lab studies, people dragging with a finger noticed delays averaging 11 ms ([Ink & Switch's summary][slow]). Show something on touch-down, even if the result takes longer.
2. **Nothing teleports.** A jump in position feels jarring, and so does a jump in speed. Springs are the only animation type that keeps both continuous when motion starts with existing speed ([Animate with springs][springs]).
3. **Always interruptible.** Thought and gesture happen in parallel, so motion must turn around from where it is. Never make someone wait for it ([fluid][fluid], [Apple's motion guidelines][hig]).
4. **One place for each thing.** What leaves one way comes back the same way. Things grow out of what was touched.
5. **No bounce by default.** Start with none. Add a little only when a flick or drag carried momentum.
6. **Keep the same object on screen.** For a large card that opens, the system zoom transition keeps the same elements in view, and can be grabbed midway ([Enhance your UI animations and transitions][zoom]).
7. **Less for frequent actions.** Apple advises against adding motion to things people do often. Standard components already have theirs.
8. **One character.** Similar things should move alike across the app.

## Why AI-built apps often miss this

This is partly inference. Emil Kowalski's [`interrupt-ui`][interrupt] skill says it plainly: people close a menu while it is still opening, while agents click once, wait and take a screenshot. A screenshot shows the start and the end, never the middle. That is how this app was checked during the usefulness pass, and every problem below was invisible in those screenshots. Animation is also easy to add as a line of code that looks right and never runs, which happened here.

## Emil's skills

[`emilkowalski/skills`][emil] is current: last updated 17 December 2026, MIT licence. `emil-design-eng` explains decisions well (how often is it seen, what is it for), but its code and values are for the web. For this app, `apple-design` and `interrupt-ui` are more useful. Use the principles and let SwiftUI supply the mechanics. Nothing was installed.

## What was measured

Release build, iPhone 17 Simulator on iOS 27.3, 44 invented recordings, screen recordings read frame by frame. Times on a real iPhone will differ. The order of events and the single-frame swaps come from the code.

| # | Moment | What happens | Principle | Cause |
|---|---|---|---|---|
| 1 | A follow-up question | The question appears below the field, then the page scrolls past it and the start of its answer to the last card | 2, 4 | `App/Views/Answer.swift:47` scrolls to `"end"`, though its comment says it scrolls to the question |
| 2 | Opening the app | Bars, then recordings, then about 0.28 s later the find drops in on top and pushes every row down. A tap at that moment hits the wrong thing | 2 | `App/Views/Home.swift:60`: finds are worked out after the list is shown |
| 3 | An answer arriving | "Looking through your recordings" for about 1.6 s, then a full page in one frame | 1, 2 | `finish` in `App/Support/Store+Chat.swift:200` changes state with no animation. The `.rise` transition at `Answer.swift:37` is attached to a reply that is already on screen, so it does not run |
| 4 | Typing the first letter | The whole page vanishes in one frame. Results came about 0.65 s later, with the page nearly empty until then | 1, 2 | `Home.swift:29-49` empties the list before the first results are ready |
| 5 | Dismissing a find | The old card shows through "You won't see that again", while rows slide over and slice it | 2, 6 | Two different rows cross-fade in one place, `Home.swift:125-143` |
| 6 | Asking | The field you typed in slides away and a second copy slides in. Your words reappear at the top with no link to where you typed | 4, 6 | Two separate `Composer`s in a standard push |
| 7 | Pressing the find | Only the words shrink. The card around them stays still, so it does not feel like one object | 6 | The press style is inside the card, `Home.swift:211-230` |
| 8 | Send and Stop buttons | They pop in and out | 2 | No transition, `Home.swift:338-350` |

**Already right:** dismissing and undoing midway turns around smoothly. Opening a moment and going back use the system push and mirror each other. No spring bounces. Reduce Motion is respected in the places checked.

## Recommended fixes, in order

1. **Follow-ups land on the new question,** at the top of the page, with the answer growing below it.
2. **Decide the find before showing the list,** so the page arrives once. If it isn't ready in time, save it for the next visit rather than pushing rows down.
3. **Let answers arrive.** The status line fades out as the answer fades in just below, over about 0.3 s. Find out what takes the 1.6 s.
4. **Keep the page until the first results are ready,** then cross-fade. No animation on later letters.
5. **Make dismissal one object:** the card fades quickly, the space closes, then the Undo line appears. No overlapping text.
6. **Press the whole card,** and open it with the system zoom so it becomes the recording. Try this one on a phone before keeping it.
7. **Fade and scale Send and Stop** in place.
8. **Asking stays a normal push for now.** Sharing one field across both screens is a larger navigation change. Revisit it if asking still feels disconnected after 1, 3 and 4.

Use one no-bounce spring for things that move and one short fade for things that don't. Remove motion that serves neither.

## What was changed (23 December)

Same Simulator, same library, recorded again. The line numbers above refer to the code before these fixes.

| # | Now |
|---|---|
| 1 | The new question moves to the top of the page and its answer fills in below it. |
| 2 | The app waits up to 0.3 s for the find, so the page arrives whole. A find that takes longer opens its own space smoothly. |
| 3 | The answer fades in as the page finishes sliding. The 1.6 s was the first question preparing its search. That now starts quietly after opening, and a question asked sooner joins it. The status line shows only if a wait passes 0.35 s. |
| 4 | The recordings stay until the first results are ready, then the page fades once. A search under way finishes before the next starts, so fast typing no longer holds results back. |
| 5 | One row: the card fades, the space closes, then the Undo line shows. Undoing midway still turns around. |
| 6 | Left as a normal push, but the page underneath no longer changes while it slides away. |
| 7 | The whole card presses, and it grows into the recording and returns to its place. The cards under an answer do the same. |
| 8 | Send and Stop fade and scale in place. |

**Also found and fixed**

- Tapping the field replaced the recordings with "Asked before" in one frame, with no visible way back. It now fades, and + becomes an ✕ that leaves the search.
- Things you delete, forget, decline or ignore close their space instead of vanishing.
- The list of AI services, and the settings for the one you pick, open in place instead of popping in.

**Two traps for next time.** Focus changes switch SwiftUI animation off, so the page change is made separately. A `List` row takes its new height at once, so its height is stepped with an `Animatable` modifier.

## How to check it from now on

- Record each moment and read the frames. No large change in a single frame unless it is intended.
- Interrupt every movement partway, and tap during it.
- Repeat with Reduce Motion on.
- Finish on a real iPhone. The Simulator cannot show touch latency, haptics, 120 Hz or how a flick feels.

## Not verified

Touch latency, dropped frames, the on-screen keyboard's movement (the Simulator used a hardware keyboard), first-run setup, the pages inside Settings and recording. "How Much Faster is Fast Enough?" (2015) was read only as an abstract, so its figure is taken from Ink & Switch.

[fluid]: https://developer.apple.com/videos/play/wwdc2018/803/
[springs]: https://developer.apple.com/videos/play/wwdc2023/10158/
[zoom]: https://developer.apple.com/videos/play/wwdc2024/10145/
[hig]: https://developer.apple.com/design/human-interface-guidelines/motion
[slow]: https://inkandswitch.com/slow-software/
[emil]: https://github.com/emilkowalski/skills
[interrupt]: https://github.com/emilkowalski/skills/blob/main/skills/interrupt-ui/SKILL.md

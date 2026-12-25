# Set up Afterthought

These steps use your own iPhone and original Plaud NotePin. Keep your original recordings, and check important tasks in the app they were sent to.

1. **Install it.** Open `Afterthought.xcodeproj` in Xcode and run the Afterthought scheme on your iPhone. To keep your team out of version control, put `DEVELOPMENT_TEAM = <your team ID>` in `Config/Local.xcconfig`, which git ignores. Apps signed with a free account expire after seven days and need installing again. Installing over the old copy keeps your library.
2. **Restoring? Do that first.** On a fresh installation, open **Settings › Backups** and restore before you record or import. Otherwise set up a key there, save it somewhere separate, and check that a backup exists outside the app. See [backups and recovery](BACKUP.md).
3. **Connect Plaud.** In the Plaud app, turn on Private Cloud Sync. In Afterthought, open **Settings › Plaud and imports**, tap **Connect Plaud** and sign in through Plaud. Then choose **Bring in all my recordings** or **Only new ones from now on**. New recordings arrive when Afterthought is open, after the Plaud app has uploaded them.
4. **Choose a speech model.** In **Settings › Transcription**, download Nano for fewer mistakes or Parakeet for speed, or stay with Apple Speech. Delete a model there at any time.
5. **Decide about audio.** **Settings › Audio** shows which recordings have audio on the iPhone, sets how long audio from Plaud stays, and downloads what's missing. Large downloads go best on Wi-Fi with the phone charging and unlocked.
6. **Tell speakers apart (optional).** Turn on **Settings › Speaker recognition** and allow the model download. In a recording, tap a speaker label to say who it is, or choose **Me** for your own lines. Ask people before saving their voice. A recognized voice only labels a transcript. It never approves anything.
7. **Choose an AI model (optional).** In **Settings › AI model**, use your ChatGPT plan, a model on your own computer, or an API key. A cloud model can read your recordings' text, and the same page lets you turn that off. Without one, search and transcripts still work.
8. **Connect apps (optional).** In **Settings › Apps**, add only what you want to use. Try a test list first and check the result in that app. Every change waits for your approval.
9. **Apple and Google calendars are separate.** **Apple Calendar and Reminders** uses EventKit and only the accounts switched on in its connection settings. Google accounts added in iOS Settings start off. **Google Calendar** uses Google's hosted Calendar MCP server and needs your own OAuth client, because Google offers no dynamic client registration:
   1. In [Google Cloud console](https://console.cloud.google.com/), create or choose a project. Enable the **Google Calendar API** and the **Google Calendar MCP API**. See Google's [MCP setup guide](https://developers.google.com/workspace/guides/configure-mcp-servers).
   2. Configure the OAuth consent screen. For yourself, use personal mode or add your account as a test user. Google issues 7-day refresh tokens to external apps in Testing, so expect to sign in again weekly in that mode.
   3. Create an OAuth client of type **iOS** with this app's bundle ID. Select **Use this client for an AI-powered agent**: without it Google returns `invalid token`.
   4. Set the client ID as the `GOOGLE_IOS_CLIENT_ID` build setting (a user-defined setting on the Afterthought target, or `GOOGLE_IOS_CLIENT_ID=… ` on the `xcodebuild` command line). An iOS client ID isn't a secret, but keep your own out of public commits. No client secret is used.
   5. In **Apps → Google Calendar**, tap **Sign in with Google** and leave every calendar permission checked. Event changes always ask first and go through the outbox like other MCP actions.

The original NotePin can upload while charging and idle on a configured 2.4 GHz network. You can also connect the Plaud app to transfer recordings. [Live verification and limitations](research/NOTEPIN-LIVE.md) cover the direct route and optional Mac test helper. No Files folder is required.

For a first session, try a transcript with timestamps, an offline restart, and an approved reminder that you then find in Reminders. What has and hasn't been tested is in [Status](STATUS.md).

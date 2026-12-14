# TaskFlow

[![TaskFlow checks](https://github.com/Huchamcham/taskflow/actions/workflows/ci.yml/badge.svg)](https://github.com/Huchamcham/taskflow/actions/workflows/ci.yml)

TaskFlow is a mobile app for teams to plan and track their work. You set up your company with its branches and departments, create projects, and break them into tasks on lists, boards, and a calendar. Anyone on the team can assign a task to a colleague and attach the files they need; the colleague submits the finished work, and the person who assigned it approves it or sends it back with a note.

Along the way, everyone gets reminders before things are due and notifications when work is assigned, commented on, or reviewed. An Insights screen shows what's done, what's overdue, and who is holding what, and a built-in AI assistant can summarise a project or suggest next steps. The app keeps working offline and syncs when the connection returns.

TaskFlow runs on Android and iOS, built with Flutter on a Supabase (Postgres) backend. It can also run as a **demo** with sample data saved on the phone, without any server.

<p>
  <img src="docs/screenshots/home.png" width="200" alt="Home with tasks needing attention">
  <img src="docs/screenshots/board.png" width="200" alt="Project board">
  <img src="docs/screenshots/task.png" width="200" alt="Task details">
  <img src="docs/screenshots/insights.png" width="200" alt="Insights dashboard">
</p>
<p>
  <img src="docs/screenshots/projects.png" width="200" alt="Projects list with due dates">
  <img src="docs/screenshots/home_dark.png" width="200" alt="Home in dark mode">
</p>

## Features

- **Projects and boards:** list, Kanban board (drag cards between sections), and calendar views; sections, subtasks, labels, priorities, due dates, recurring tasks, and project due dates.
- **Companies:** create a company with optional branches (locations or regions) and departments, Owner/Admin/Member roles, and add people by email or invite code. Anyone in a company can create tasks in its projects and assign any colleague.
- **Assign, submit, review:** attach brief files when assigning; the assignee submits their finished file, and the person who assigned it approves or sends it back with a note.
- **Viewers:** clients or stakeholders can follow a project, comment, and download files without editing.
- **Collaboration:** comments with @mentions, a per-task activity history, live updates between devices, and search with filters.
- **Notifications:** push notifications for assignments, comments, mentions, and reviews (Firebase Cloud Messaging), plus on-device reminders for task and project due dates and a daily overdue summary at a time you choose.
- **Insights:** completed work per week, status breakdown, open and overdue work per person, and progress per project.
- **Offline mode:** the last workspace is saved on the phone; changes made offline are queued and synced in order when the connection returns.
- **AI assistant:** summarises a project, suggests subtasks, and drafts tasks you confirm before they are created (Gemini free tier, key kept on the server).
- **Accounts:** email or Google sign-in, several accounts on one phone with quick switching, profile photos, light and dark themes.

## How it is built

| Area | Implementation |
| --- | --- |
| App | Flutter (Material 3), Riverpod for state, go_router with a session guard |
| Data | Immutable Dart models behind one repository interface, with demo, Supabase, and offline implementations |
| Database | Postgres on Supabase: Row Level Security on every table, and all writes through checked `security definer` functions |
| Live updates | Private per-account Realtime channels that trigger an authorized refresh |
| Files | Supabase Storage with per-project access rules |
| Server code | Supabase Edge Functions (Deno/TypeScript) for the AI assistant and push delivery |
| Notifications | Database triggers queue pushes, an Edge Function sends them through FCM; due-date reminders are scheduled on the phone |
| Tests | Flutter unit and widget tests, pgTAP database tests, and Deno tests, run by GitHub Actions along with Android and iOS builds |

## Run the mobile demo

Install the latest stable Flutter SDK (3.47 or newer) and set up an Android emulator or phone. iOS builds need a Mac with Xcode (see **iOS** below); GitHub Actions also builds the iOS app on every push. [Flutter installation guide](https://docs.flutter.dev/install)

Run these commands from the `taskflow` folder.

```sh
flutter pub get
flutter devices
flutter run
```

The demo opens **Home** with sample projects, due tasks, and project progress. Use the sliders icon to show, hide, and reorder Home cards. Layout preferences, recent tasks, and comment drafts are saved on the device for each account. Open **Profile → Appearance** to choose **System**, **Light**, or **Dark**. In a project, tap **Board** and hold a card to drag it. The task details screen also has a **Move task** action.

In a task comment, use the **@** button to select teammates. The comment appears in **Comments mentioning me** on each selected teammate’s Home screen. For a linked Supabase project, apply `0004_comment_mentions.sql` with `supabase db push` to enable posting mentions.

### Installable Android demo

With the Android SDK configured, run `flutter build apk --debug`. The file is `build/app/outputs/flutter-apk/app-debug.apk`. The included CI workflow builds the same APK as an artifact named `taskflow-demo-apk` when the source is added to a GitHub repository.

## Connect a Supabase project

1. Start a local stack with `supabase start`, or link a new hosted Supabase project with `supabase link --project-ref YOUR_PROJECT_REF` and apply the migrations with `supabase db push`. The local stack applies the sample data. For a hosted workspace, apply only the migrations.
2. Enable email/password signup, set the minimum password length to at least eight, and enable **Confirm email**. Add `com.hucham.taskflow://auth-callback` to the allowed redirect URLs. Keep Realtime enabled. The client subscribes to private channels.
3. Run with the project URL and the **publishable** key. The legacy anon key also works. Keep any service-role keys and private credentials on the server.

```sh
flutter run --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co --dart-define=SUPABASE_PUBLISHABLE_KEY=sb_publishable_YOUR_KEY
```

On the Android emulator, use `http://10.0.2.2:54321` for local Supabase and use the local publishable key from `supabase status`. The generated Android debug runner allows local HTTP. For local email confirmation, open Mailpit at `http://127.0.0.1:54324` on your development computer and open the confirmation link from a browser that can reach the local Auth endpoint. If you test confirmation on a physical device, use a reachable local network address for both the app and Auth link or use a hosted development project.

The local seed includes `alex@taskflow.example` (owner), `sam@taskflow.example` (member), and `jules@taskflow.example` (outside the seeded project). Their local-only password is `TaskFlowDemo123!`.

### Google sign-in and multiple accounts

1. In Google Cloud Console, set up the OAuth consent screen (External) and add your Google address as a test user.
2. Create an OAuth client ID of type **Web application**. Add `https://YOUR_PROJECT.supabase.co/auth/v1/callback` as an authorized redirect URI.
3. In Supabase, open **Authentication → Sign In / Providers → Google**, turn it on, and paste the client ID and client secret there. Keep the client secret out of the app and the repository.
4. Make sure `com.hucham.taskflow://auth-callback` is in **Authentication → URL Configuration → Redirect URLs**.

New Google accounts pick their own name the first time they sign in and start with their Google photo. Anyone can upload a profile photo from **Edit profile**; photos go to the public `avatars` storage bucket, where only the owner can add or remove theirs. Profile lists every account signed in on the device. Tap one to switch, use **Add account** to sign in to another, and **Sign out** to end the active session and move to the next saved account. Each saved account keeps its refresh token in the same device storage that Supabase uses for the active session.

### Reminders

The phone schedules reminders at your chosen **Reminder time** (9:00 AM unless you change it in **Profile → Notifications**), with no server involved:

- **Tasks:** for unfinished tasks assigned to you, the day before, on the due date, or both (the default). Tasks in review or done are skipped.
- **Projects:** projects can have an optional due date (set it in **Edit project**). Owners and members are reminded the day before and on the day, and once more the day after if tasks are still open. Viewers are not reminded. The project list shows "Due Jan 15", or "Overdue since Jan 15" in red.
- **Daily overdue summary:** every day at that time, which of your projects have overdue tasks or are past their due date. It is planned a week ahead and recalculated whenever the workspace changes.

Change these in **Profile → Notifications**. Tapping a reminder opens its task or project, and the summary opens Insights. Reminders follow the active account and use inexact alarms, so they need no exact-alarm permission and may arrive a few minutes late. The app compiles against Android SDK 37, as `flutter_local_notifications` requires.

### Push notifications

People get a push notification when someone assigns them a task, comments on their task or mentions them, submits work for them to review, or approves or returns their work. Nobody is notified about their own actions. Database triggers queue each notification in `push_outbox`, and the `push` Edge Function sends the queue through Firebase Cloud Messaging. Apps ask it to run after changes, and anything it misses goes out the next time it runs. A phone belongs to the account that is active on it. Signing out removes it, and **Profile → Notifications → Activity notifications** turns it off.

Setup: create a Firebase project, add the Android app `com.hucham.taskflow`, and put `google-services.json` in `android/app/` (it is gitignored, and without it the app builds without push). Then generate a service account key in Firebase (**Project settings → Service accounts**) and run `tool\deploy_push.bat`, which stores the key as the `FCM_SERVICE_ACCOUNT` Supabase secret, applies the migration, and deploys the function. Keep that key file out of the repository.

### Offline mode

Each time the workspace loads, a copy is saved on the phone for the signed-in account. When the server cannot be reached, the app shows that copy with a banner, and everyday changes still work: tasks, sections, comments, labels, submissions, reviews, project edits, and your profile. They are applied to the saved copy straight away and queued. The app retries every 20 seconds (or when you tap **Retry**) and sends the queue in order. Things created offline get the server's ids as they are created, so later changes to them still land. If the server refuses a queued change, for example because someone deleted that task meanwhile, the app says which one. Changes that need the server (files, invitations, joining companies, creating projects, the assistant) say so while offline.

### iOS

The `ios/` project is set up (bundle ID `com.hucham.taskflow`, iOS 15 or newer) with the sign-in return link, photo and camera permission text, background push, and notifications that show while the app is open. Building it needs a Mac with Xcode:

1. On the Mac, clone the repo, run `flutter pub get`, then open `ios/Runner.xcworkspace` in Xcode.
2. Under **Runner → Signing & Capabilities**, pick your Apple team, then add the **Push Notifications** and **Background Modes → Remote notifications** capabilities.
3. For push: in Firebase, add an iOS app with bundle ID `com.hucham.taskflow`, download `GoogleService-Info.plist`, and drag it into the `Runner` folder in Xcode (it is gitignored). Then create an APNs key in your Apple Developer account and upload it under Firebase **Project settings → Cloud Messaging → Apple app configuration**. Push needs a paid Apple Developer account and a real iPhone; everything else runs in the Simulator.
4. Run with `flutter run --dart-define-from-file=config.local.json` and pick the iPhone or Simulator.

Without `GoogleService-Info.plist` the app runs normally without push.

### Invitation behavior

Inviting a verified account adds the person to the project. A new address is saved under **Pending invitations**. Use **Copy invitation text** to share it with a teammate. The membership is granted when that teammate confirms the matching address. Supabase sends the signup confirmation email through its Auth configuration.

## Design notes

The workspace snapshot loads the data visible to the signed-in account in one request. This keeps the list, board, and project counters consistent for the small teams in the brief. Individual task edits send only the changed fields. Board moves show immediately and roll back if the save is rejected.

### Improvements from the brief

- Confirmed email addresses claim invitations. The profile directory stores names and avatars, with emails kept in Supabase Auth.
- Database constraints keep tasks, sections, subtasks, and assignees inside their own project. Removing a member clears their assignments in that project.
- Task moves and section deletion run within a project transaction. Task status stays independent of the board column, and the database sets or clears the completion timestamp.
- Users can move a card from task details, which gives them a tap-based alternative to dragging. Failed saves preserve the task draft and offer a retry.

## Verify before release

```sh
flutter analyze
flutter test
supabase test db
deno test supabase/functions
```

GitHub Actions runs all of these on every push, and also builds the Android APK (downloadable from the run as `taskflow-demo-apk`) and the iOS app for the Simulator.

The Flutter suites cover theme persistence, the demo workspace, quick-add and autosave, list and board preference, auth-form validation, and rollback after a rejected move. The database suite exercises access from different accounts, invitation claiming, permissions, and task and section rules.

For the two-device check, sign in as Alex on one device and Sam on the other. Move a card and post a comment as Alex. Sam should see both changes automatically. Sign in as Jules before inviting that account and check that the project is hidden. Remove Sam and check that the project disappears from Sam’s account and their project assignments clear. Finally, restart in both Light and Dark mode and review the list, board, task details, and dialogs at a larger system text size.

## License

MIT. See [LICENSE](LICENSE).

# MyRoutine

**Train. Track. Level up.**

MyRoutine is an offline-first Flutter app for strength training, GPS cardio, workout planning, and fitness communities. The current Android release is **2.15.7**, available from the [MyRoutine website](https://myroutine-app.vercel.app/). The repository includes [iOS build instructions](flutter_app/BUILD_IOS.md) for building and signing the Flutter app on a Mac.

## Features

| Area | What you can do |
| --- | --- |
| **Home and Train** | See today's plan and recent workouts. Start a freestyle session or choose from eight presets, including Dumbbell only, Bodyweight, Core & holds, and Upper body. Plan a weekly split or save reusable templates with supersets, rep ranges, and per-exercise rest. |
| **Workout logging** | Log weighted, bodyweight, assisted, timed, and cardio sets in kg or lb where applicable. Drag exercises to reorder them during a session or when editing history. Track set type and RPE, run a plank stopwatch, and use rest alerts with skip and extend controls. With notifications enabled, Android shows elapsed time and completed sets during workouts. Pause and resume drafts, edit saved sessions, and undo a deletion. Review suggested progression targets before applying them. |
| **Cardio** | Record GPS runs, walks, rides, and hikes. Count steps on supported phones during runs, walks, and hikes. See distance, pace, kilometre splits, moving time, goals, and route maps. Use optional auto-pause and audio cues. On Android, pause, resume, or finish from the ongoing notification and see live metrics on the lock screen. |
| **Progress and Quests** | Review your workout journal, strength and volume trends, consistency, bodyweight, and personal bests. Open **Progress → Quests** for XP, named ranks, trophies, and weekly rewards. Set training reminders and record hydration and bodyweight check-ins. |
| **Workout assistant** | Ask about training or workout history, get a weekly coach review, recap a cardio session, generate a reusable routine, or adapt a workout to your time and equipment. Online coaching uses NVIDIA Nemotron through Supabase. An optional on-device model is available after a one-time download. You review changes before saving or applying them. |
| **Community** | Browse photos, milestones, and workout result cards. Reply, mention people, manage post audiences, and mute individual threads. The Profile tab holds your bio, followers, following, and private **Liked posts**. Send a routine directly or post it as a reusable template. Save shared routines into named collections and credit the creator when you share your adaptation. The bottom bar hides as you swipe up through Community and returns when you swipe down. |
| **Gyms and coaching** | Apply for gym ownership verification, invite members and trainers, and assign trainers to trainees. Assigned trainers can see consented workout summaries and publish versioned gym routines. Private notes and GPS routes stay out of coaching summaries. Members can use their latest downloaded gym routine offline. |
| **Friend and gym challenges** | Compete in timed planks, weekly consistency, running distance, and team workout goals. Eligible synced workouts count automatically after joining an activity challenge. |
| **Account and backup** | Sign in with Google or verified email. Sync saved workouts, routines, templates, check-ins, and rewards through Supabase. Keep training offline, export CSV or a full JSON backup, and choose Light, Dark, or System appearance. |

### Find workouts and people

Search the exercise library, workout history, and templates by partial names, muscles, or equipment. Try `chest` to find Cable Fly or `dumbbell workout` to find workouts that use dumbbells. Community search ranks matching people, verified gyms, templates, visible posts, and challenges you've joined. Use `*` or `.*` for a wildcard and `|` for alternatives, as in `pla.*|bench`.

### Install and sync

- The signed Android installer is `MyRoutine-Flutter-2.15.7.apk`. Install it as an Android app update to keep your local data.
- On the phone with your data, open **You → Account and cloud sync**. Tap **Sync this phone** or **Sync now**, then sign in with the same verified account on the other device. A fresh installation can restore the backup automatically. Unfinished drafts stay on the device where you created them.
- Community is live on the production Supabase project. MyRoutine 2.10.0 continues to use the same backup service.

For a source build, see the [Flutter setup and backend guide](flutter_app/README.md). For migration from the original Android app, see the [Flutter migration notes](FLUTTER_MIGRATION.md).

## Source directories

- [Flutter application](flutter_app) contains the Android and iOS projects, app assets, and tests.
- [Supabase backend](supabase) contains database migrations, backend tests, and the Edge Functions for coaching and Community notifications.
- [Website](myroutine-website) contains the public download site and sample app screenshots.
- [Legacy Firebase backend](firebase) contains the original sync and coaching functions for older clients.

## License

This repository does not include a project license file.

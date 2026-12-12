<p align="center">
  <img src="assets/readme/icon.webp" alt="ChatUpp app icon" width="180">
</p>

<h1 align="center">ChatUpp</h1>

---

<p align="center">
  A real-time iOS messenger built with Swift, UIKit and SwiftUI — private and group chats with text, photos,
  <br>
  voice messages and stickers, reactions and replies, live presence, search, and themes you can make your own.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Swift-5.0-F05138" alt="Swift 5.0">
  <img src="https://img.shields.io/badge/iOS-17%2B-007AFF" alt="iOS 17+">
  <img src="https://img.shields.io/badge/UIKit%20%2B%20SwiftUI-hybrid-5E5CE6" alt="UIKit and SwiftUI">
  <img src="https://img.shields.io/badge/Firebase-Auth%20%7C%20Firestore%20%7C%20Realtime-FFCA28?logo=firebase&logoColor=black" alt="Firebase">
  <img src="https://img.shields.io/badge/status-work%20in%20progress-yellow" alt="Status: work in progress">
</p>

---

<h2 align="center">See it in action</h2>

<table>
<tr>
<td align="center" width="25%">
<video width="100%" poster="assets/readme/hero/posters/audio.webp" controls muted loop playsinline preload="metadata">
<source src="assets/readme/hero/audio.mp4" type="video/mp4">
</video>
<br>
<sub><b>Voice messages</b></sub>
<br>
<sub><a href="assets/readme/hero/audio.mp4">▶ Watch demo</a></sub>
</td>
<td align="center" width="25%">
<video width="100%" poster="assets/readme/hero/posters/stickers_cut.webp" controls muted loop playsinline preload="metadata">
<source src="assets/readme/hero/stickers_cut.mp4" type="video/mp4">
</video>
<br>
<sub><b>Stickers</b></sub>
<br>
<sub><a href="assets/readme/hero/stickers_cut.mp4">▶ Watch demo</a></sub>
</td>
<td align="center" width="25%">
<video width="100%" poster="assets/readme/hero/posters/group_this.webp" controls muted loop playsinline preload="metadata">
<source src="assets/readme/hero/group_this.mp4" type="video/mp4">
</video>
<br>
<sub><b>Reactions and replies</b></sub>
<br>
<sub><a href="assets/readme/hero/group_this.mp4">▶ Watch demo</a></sub>
</td>
<td align="center" width="25%">
<video width="100%" poster="assets/readme/hero/posters/join_group_.webp" controls muted loop playsinline preload="metadata">
<source src="assets/readme/hero/join_group_.mp4" type="video/mp4">
</video>
<br>
<sub><b>Join a group</b></sub>
<br>
<sub><a href="assets/readme/hero/join_group_.mp4">▶ Watch demo</a></sub>
</td>
</tr>
</table>

## Contents

- [Features](#features)
  - [Sign-in and registration](#sign-in-and-registration)
  - [Chats list](#chats-list)
  - [Private chats](#private-chats)
  - [Group chats](#group-chats)
  - [Search](#search)
  - [Themes and appearance](#themes-and-appearance)
  - [Profile and settings](#profile-and-settings)
- [Tech stack](#tech-stack)
- [Architecture](#architecture)
- [Getting started](#getting-started)
- [Cloud Functions](#cloud-functions)
- [Project status](#project-status)

## Features

### Sign-in and registration

- **Email and password** sign-in and sign-up
- **Google Sign-In** with token-based authentication against Firebase Auth
- **Phone number sign-in** — enter your number with a country picker, then verify the SMS one-time code
- Pick a **username** and profile photo to finish registration
- Secure account flows: re-authentication before sensitive actions such as deleting your profile

<p align="center">
  <img src="assets/readme/features/login/login-options.webp" alt="ChatUpp login screen with sign-in options" width="32%">
  <img src="assets/readme/features/login/phone-login.webp" alt="ChatUpp phone number sign-in screen" width="32%">
</p>
<p align="center"><sub>Sign-in options · Phone number sign-in</sub></p>

### Chats list

Your home screen with every conversation in one place:

- Private and group chats side by side, with avatars, last-message previews, timestamps and unseen-message dividers
- **Seen ticks** — sent-style ticks that fill in once the other side has seen your message
- **Online indicators** — a green dot and presence status driven by the Realtime Database
- Message previews that adapt to the content: text, `Sticker`, photo or voice message
- Skeleton placeholders while chats load, backed by a local Realm cache so the list renders instantly offline

<p align="center">
  <img src="assets/readme/features/chats/chats.webp" alt="ChatUpp chats list with private and group conversations" width="30%">
</p>
<p align="center"><sub>The chats list</sub></p>

### Private chats

A full-featured conversation screen built around a custom message layout engine:

- **Text messages** with an auto-growing input bar, and **photo messages** with captions — tap a photo to open it in a full-screen browser
- **Voice messages** — record in the input bar, play back with a waveform scrubber and playback controls; you can reply directly to a voice message
- **Stickers** from sticker packs — animated stickers rendered with ThorVG, sent from the sticker picker above the keyboard
- **Replies** — swipe/long-press to reply, with the quoted message shown above your text and as a `Reply to …` header in the input bar
- **Reactions** — 16 emoji reactions with a spring-animated panel, reaction badges on messages, and a sheet showing who reacted
- **Long-press message menu** — Reply, Copy, and for your own messages: Edit and Delete; owners can also see who has seen a message (`Seen by`)
- **Seen tracking** per message, with unseen-message dividers and sync services keeping counters consistent
- **Offline support** — messages are cached locally in Realm and pending messages sync automatically when connectivity returns

<p align="center">
  <img src="assets/readme/features/private-chat/sticker-audio-text.webp" alt="Private chat with text and sticker messages" width="23%">
  <img src="assets/readme/features/private-chat/voice-message.webp" alt="Private chat with a voice message" width="23%">
  <img src="assets/readme/features/private-chat/photo-message.webp" alt="Private chat with a photo message" width="23%">
  <img src="assets/readme/features/private-chat/sticker-audio-text-2.webp" alt="Private chat with stickers and text" width="23%">
</p>
<p align="center"><sub>Text, voice, photo and sticker messages</sub></p>

### Group chats

- **Create a group** in a few steps: pick members (searching your users as you type), then set the group name and photo — with photo cropping built in
- **Group info screen** — group photo, participant list and count, and tools to manage the group, including adding new members
- Multi-party conversations with **per-sender names and colours**, seen-by tracking per message, and reactions/replies just like in private chats
- **System events** rendered inline in the timeline — group created, members joining and leaving
- **Join existing groups** — open a group you are not a member of to preview it, then tap `Join` (see the demo at the top of this page)

<p align="center">
  <img src="assets/readme/features/group-chat/create-group.webp" alt="Creating a new ChatUpp group" width="23%">
  <img src="assets/readme/features/group-chat/add-members.webp" alt="Adding members to a ChatUpp group" width="23%">
  <img src="assets/readme/features/group-chat/group-chat.webp" alt="ChatUpp group conversation" width="23%">
  <img src="assets/readme/features/group-chat/group-info.webp" alt="ChatUpp group info screen" width="23%">
</p>
<p align="center"><sub>Create a group · Add members · Group conversation · Group info</sub></p>

### Search

- Search across **people and groups** from the chats screen — results open the conversation, or a group preview you can join
- Dev builds use **Algolia** indexes for fast user/group lookup; the app also searches locally against already-fetched users

<p align="center">
  <img src="assets/readme/features/search/search.webp" alt="Searching chats and groups in ChatUpp" width="30%">
</p>
<p align="center"><sub>Search people and groups</sub></p>

### Themes and appearance

- Browse **theme packs** in a visual grid, preview each theme, and apply it in one tap
- Themes restyle the whole app — chat backgrounds are full-screen artwork (images are downloaded and cached locally), so every conversation can have its own mood
- Managed from `Settings → Appearance`

<p align="center">
  <img src="assets/readme/features/themes/themes.webp" alt="ChatUpp theme packs selection screen" width="30%">
</p>
<p align="center"><sub>Theme packs</sub></p>

### Profile and settings

- **Edit profile** — change your name, username and profile photo
- **Appearance** — jump straight to theme selection
- **Log out**, and **Delete profile** with confirmation and re-authentication (email, phone or Google) before the account is removed

<p align="center">
  <img src="assets/readme/features/profile-settings/settings.webp" alt="ChatUpp settings screen" width="30%">
</p>
<p align="center"><sub>Settings</sub></p>

## Tech stack

| Area | Technology |
| --- | --- |
| Language | Swift 5 |
| UI | UIKit (chat list, chat room) + SwiftUI (group creation, themes, profile screens) |
| Architecture | MVVM with a Coordinator, service mediators and use-case services |
| Backend | Firebase — Auth, Cloud Firestore, Realtime Database, Cloud Functions (Node.js) |
| Presence | Realtime Database `is_active` / `last_seen`, synced to Firestore by Cloud Functions |
| Local storage | Realm — message/chat caching, offline queue (`PendingMessageSyncService`) |
| Media storage | Supabase Storage (photos, voice messages, avatars) |
| Search | Algolia (Dev builds), with local search fallback |
| Images | Kingfisher, TOCropViewController (avatar/group photo cropping), SKPhotoBrowser |
| Stickers | ThorVG rendering for animated sticker assets |
| Phone input | Local Swift package `Packages/FlagPhoneNumber` (country picker + libPhoneNumber formatting) |
| Loading UI | SkeletonView placeholders, NVActivityIndicatorView |

All third-party dependencies are managed with **Swift Package Manager** — no CocoaPods required. Open the project through `ChatUpp.xcworkspace`.

## Architecture

```
ChatUpp/
├── Core/                  # Feature screens
│   ├── Chats/             # Chat list + chat room (cells, reactions, stickers, input bar)
│   ├── Groups/            # Group creation flow
│   ├── Login/             # Email, Google and phone sign-in
│   ├── Registration/      # Username registration
│   ├── Settings/          # Profile editing, themes, account deletion
│   ├── Tabbar/            # Root tab bar
│   └── Coordinator/       # App navigation
├── Authentication/        # Firebase Auth (email / Google / phone OTP)
├── Databases/
│   ├── Firestore database/   # Users & chats in Firestore
│   ├── Realtime database/    # Presence (online status, last seen)
│   ├── Realm database/       # Local cache & offline storage
│   └── Supabase storage/     # Media uploads
├── AlgoliaSearch/         # Algolia-backed user/group search (Dev)
├── Network/               # NetworkMonitor connectivity tracking
├── Services/              # Pending-message sync, cache, keyboard, permissions
└── Firebase/              # Per-environment config (Dev / Prod), copied into the bundle at build time
functions/                 # Firebase Cloud Functions (presence sync)
```

Realtime behaviour is layered on purpose: Firestore listeners drive chat content, Realm serves cached messages instantly (including offline), a `PendingMessageSyncService` flushes queued messages when `NetworkMonitor` reports connectivity again, and Cloud Functions keep Realtime presence and Firestore user documents in sync.

## Getting started

### Prerequisites

- Xcode with the iOS 17 SDK (deployment target iOS 17.1)
- A Firebase project (free Spark plan is enough to explore)
- Optionally: an Algolia application (Dev search) and a Supabase project (media storage)

### 1. Clone and open

```bash
git clone https://github.com/pripandrei/ChatUpp.git
cd ChatUpp
open ChatUpp.xcworkspace
```

Dependencies resolve automatically via Swift Package Manager. The local `FlagPhoneNumber` package lives in `Packages/`.

### 2. Configure Firebase

The project has two environments — `Dev` and `Prod` — and a build phase copies the matching config into the app bundle:

- **Dev:** put your `GoogleService-Info.plist` in `ChatUpp/Firebase/Dev/`
- **Prod:** put your `GoogleService-Info.plist` in `ChatUpp/Firebase/Prod/`

In your Firebase console, enable these Auth providers: **Email/Password**, **Google**, and **Phone**. Deploy the bundled rules and indexes from the repo root:

```bash
firebase deploy --only firestore:rules,firestore:indexes,database
```

### 3. Configure search and storage (optional)

- **Algolia (Dev scheme):** add your application ID and search/admin keys to `ChatUpp/Firebase/Dev/APIKeys.plist` — Dev builds use Algolia for user/group search.
- **Supabase Storage:** set your project URL and anon key in `ChatUpp/Supporting files/SupabaseConfig.swift` — media (photos, voice messages, avatars) is uploaded there.

### 4. Run

Select the **`ChatUpp-Dev`** scheme and run on an iOS 17+ simulator or device. The `ChatUpp-Prod` scheme uses the Prod Firebase config instead.

Or from the terminal (defaults to the Dev scheme on the booted simulator):

```bash
./build.sh        # Dev
./build.sh -p     # Prod
```

## Cloud Functions

Presence data lives in the Realtime Database and is mirrored into Firestore user documents by the functions in `functions/` (Node.js 18):

```bash
cd functions
npm install
firebase deploy --only functions
```

## Project status

ChatUpp is a personal project under active development — features land frequently, and the Dev/Prod split (separate bundle IDs and Firebase configs) mirrors how the app is actually built and shipped. Contributions and issues are welcome.

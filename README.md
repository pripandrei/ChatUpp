<p align="center">
  <img src="assets/readme/icon.webp" alt="ChatUpp app icon" width="180">
</p>

<h1 align="center">ChatUpp</h1>

---

<p align="center">
  A real-time messaging app for iOS built with Swift —<br>
  private and group conversations, voice messages, stickers, photos and reactions,<br>
  fast search, and themes to make every chat feel like yours.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Swift-5.0-F05138" alt="Swift 5.0">
  <img src="https://img.shields.io/badge/iOS-17%2B-007AFF" alt="iOS 17+">
  <img src="https://img.shields.io/badge/UIKit%20%2B%20SwiftUI-hybrid-5E5CE6" alt="UIKit and SwiftUI">
  <img src="https://img.shields.io/badge/Firebase-Auth%20%7C%20Firestore%20%7C%20Realtime-FFCA28?logo=firebase&logoColor=black" alt="Firebase">
  <img src="https://img.shields.io/badge/status-stable-brightgreen" alt="Status: stable">
  <img src="https://img.shields.io/badge/license-MIT-blue" alt="License: MIT">
</p>

---

<h2 align="center">See it in action</h2>

<table>
<tr>
<td align="center" width="25%">
<a href="https://github.com/user-attachments/assets/d3988d75-f602-436f-9739-35ce9d4585a5"><img src="assets/readme/hero/demos/audio.webp" alt="Voice messages demo" width="100%"></a>
<br>
<sub><b>Voice messages</b></sub>
<br>
<sub><a href="https://github.com/user-attachments/assets/d3988d75-f602-436f-9739-35ce9d4585a5">▶ Watch demo</a></sub>
</td>
<td align="center" width="25%">
<a href="https://github.com/user-attachments/assets/0a1adab6-2853-473e-bd06-3d8b6a29521d"><img src="assets/readme/hero/demos/stickers_cut.webp" alt="Stickers demo" width="100%"></a>
<br>
<sub><b>Stickers</b></sub>
<br>
<sub><a href="https://github.com/user-attachments/assets/0a1adab6-2853-473e-bd06-3d8b6a29521d">▶ Watch demo</a></sub>
</td>
<td align="center" width="25%">
<a href="https://github.com/user-attachments/assets/e2a611f1-5aac-440c-a75c-ef8e29773ebd"><img src="assets/readme/hero/demos/group_this.webp" alt="Reactions and replies demo" width="100%"></a>
<br>
<sub><b>Reactions and replies</b></sub>
<br>
<sub><a href="https://github.com/user-attachments/assets/e2a611f1-5aac-440c-a75c-ef8e29773ebd">▶ Watch demo</a></sub>
</td>
<td align="center" width="25%">
<a href="https://github.com/user-attachments/assets/286624ca-bd28-4318-9041-29b4769305c5"><img src="assets/readme/hero/demos/join_group_.webp" alt="Join a group demo" width="100%"></a>
<br>
<sub><b>Join a group</b></sub>
<br>
<sub><a href="https://github.com/user-attachments/assets/286624ca-bd28-4318-9041-29b4769305c5">▶ Watch demo</a></sub>
</td>
</tr>
</table>

## Contents

- [About](#about)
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
- [Project status](#project-status)
- [License](#license)

---

## About

ChatUpp is an iOS messenger focused on fast, expressive everyday conversations. It combines a UIKit core with SwiftUI screens, uses Firebase for authentication, real-time data, local Realm and remote Firestore databases along with supabase storage, Algolia for instant search across users/chats and other services and features.

---

## Features

### 🔐  Sign-in and registration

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

### 💬 Chats list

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

### 🗨️ Private chats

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

### 👥 Group chats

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

### 🔍 Search

- Search across **people and groups** from the chats screen — results open the conversation, or a group preview you can join
- Dev builds use **Algolia** indexes for fast user/group lookup; the app also searches locally against already-fetched users

<p align="center">
  <img src="assets/readme/features/search/search.webp" alt="Searching chats and groups in ChatUpp" width="30%">
</p>
<p align="center"><sub>Search people and groups</sub></p>

### 🎨 Themes and appearance

- Browse **theme packs** in a visual grid, preview each theme, and apply it in one tap
- Themes restyle the whole app — chat backgrounds are full-screen artwork (images are downloaded and cached locally), so every conversation can have its own mood
- Managed from `Settings → Appearance`

<p align="center">
  <img src="assets/readme/features/themes/themes.webp" alt="ChatUpp theme packs selection screen" width="30%">
</p>
<p align="center"><sub>Theme packs</sub></p>

### ⚙️ Profile and settings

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
| Backend | Firebase — Auth, Cloud Firestore, Realtime Database, Cloud Functions (Node.js, optional) |
| Presence | Realtime Database `is_active` / `last_seen`, read directly by the app; optional Cloud Functions sync them to Firestore |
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
functions/                 # Optional Firebase Cloud Functions (presence sync, Blaze plan)
```

Realtime behaviour is layered on purpose: Firestore listeners drive chat content, Realm serves cached messages instantly (including offline), a `PendingMessageSyncService` flushes queued messages when `NetworkMonitor` reports connectivity again, and presence is read directly from the Realtime Database. The optional Cloud Functions in `functions/` additionally mirror presence between the Realtime Database and Firestore (see Configure Firebase below).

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

> **Note:** a Firebase configuration file (`GoogleService-Info.plist`) is not included in this repository. Add your own — see [Configure Firebase](#Configure Firebase) below.
    Also, Firebase Cloud Functions and the Algolia search extension are only available on the Blaze plan (default is Spark). Deploying the Cloud Functions is **optional for both schemes** (see below) — neither Dev nor Prod requires them, so prefer the Prod scheme for project review purposes to bypass the plan limits.

### 2. Configure Firebase

- Create a project in the [Firebase console](https://console.firebase.google.com/) and register an iOS app.
- Place your `GoogleService-Info.plist` in `ChatUpp/Firebase/Dev` or `ChatUpp/Firebase/Prod` (matching environment folders are already in the repo).
- In your Firebase console, enable these Auth providers: **Email/Password**, **Google**, and **Phone**
- Deploy the security rules and indexes from the repo root:
  ```bash
  firebase deploy --only firestore:rules,firestore:indexes,database
  ```
- (Optional, both schemes — Blaze plan only) Deploy the Cloud Functions in `functions/` to sync presence between the Realtime Database and Firestore. The app works without them; deployment is per Firebase project (see `.firebaserc`):
  ```bash
  cd functions
  npm install
  firebase deploy --only functions                  # default («dev») project
  firebase deploy --only functions --project prod   # «prod» project (optional)
  ```
- (Dev scheme only) Configure Algolia keys for the search features (see Configure search and storage below).


### 3. Configure search and storage (optional)

- **Algolia (Dev scheme):** add your application ID and search/admin keys to `ChatUpp/Firebase/Dev/APIKeys.plist` — Dev builds use Algolia for user/group search.
- **Supabase Storage:** preconfigured in `ChatUpp/Supporting files/SupabaseConfig.swift` with the author's project — media (photos, voice messages, avatars) works out of the box. To use your own, create a Supabase project with a `chatupp` storage bucket and replace the URL and anon key there.

### 4. Run

Select the the **`ChatUpp-Prod`** scheme and run on an iOS 17+ simulator or device. The `ChatUpp-Dev` scheme uses the Dev Firebase config instead. Prefer using Prod scheme

Or from the terminal (defaults to the Dev scheme on the booted simulator):

```bash
./build.sh        # Dev
./build.sh -p     # Prod
```

## Project status

ChatUpp is a personal project under active development — features land frequently, and the Dev/Prod split (separate bundle IDs and Firebase configs) mirrors how the app is actually built and shipped. Contributions and issues are welcome.

## License

ChatUpp is released under the [MIT License](LICENSE). Third-party dependencies retain their own licenses — see their respective `LICENSE` files (e.g. `Packages/FlagPhoneNumber/LICENSE`, Apache-2.0).

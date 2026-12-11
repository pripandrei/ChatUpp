//
//  FootNote.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 7/3/25.
//

//MARK: - [1].

/// We disable insertion animation, because we need to both
/// animate insertion of message and scroll to bottom at the same time.
/// If we dont do this, conflict occurs and results in glitches
/// Instead we will animate contentOffset
/// This is not the case if table content is scrolled,
/// meaning, cell is not visible


//MARK: - [2].
/// When additional messages are fetched,
/// and they contain very last/recent message,
/// it will not be added through code above,
/// because it already exists in realm
/// This dirty fix adds last (recent) message to realm
/// so that it becomes managed

//MARK: - [3].
/// wait for initial table scroll to finish,
/// before fetching and inserting messages
/// (some times messages are fetched and inserted in table view
/// faster than scroll is finished, resulting in a glitch)

//MARK: - [4].
/// There are two listeners that are set to recent message
/// one in this view model, and second in ChatRoom view model.
/// This cause timing bug with adding new received recent message.
/// So we do not update recent message here if ChatRoomVC is currently opened.
/// We will do it if chat room vc is closed

//MARK: - [5].
/// If first index path at row 0 and section 0 is not visible
/// we should insert rows/sections with animation 0.0
/// this makes table view to not shift its contentOffset after insertion

//MARK: - [6].
/// Firebase listeners, in regards to it's remove of documents feature, works inconsitent.
/// If chat is already opened and listener is already attached to messages,
/// it will detect changes/removals, as long as you stay in chat and don't remove listener.
/// However, this is not the case if chat is closed and documents were removed.
/// On opening chat, and attaching listener it will some times give removed docs, and some times not.
/// We can't rely on this behavior so we introduce our own removed messages checker,
/// which will compare messages from local db with those from remote db,
/// and remove those that are not present in remote but are in local.
/// FIREBASE YOU CAN DO BETTER !!!!

//MARK: - [7].
/// If unseen messages count from realm are equal to that from firebase,
/// it means that we have all unseen messages up to recent one,
/// so we can safely attach listener to upcoming messages.
/// If realms unseen count is bigger, it still safe to attach listener
/// because it means that some messages were removed from remote db,
/// before synchronization with local was made,
/// but we still can grab last message and listen up from it by id
/// (or timestamp if last message was removed. See how addListenerToUpcomingMessages works)

//MARK: - [8].
/// When we don't posses the range of messages from the last paginated one, till the chat recent message,
///  then there is a gap of messages in our local db that needs to be fetched from remote db.
/// So we need to dropLast (chat recent message) to not display it in chat and
/// fetch/paginate from remote db until we hit recent message to display

//MARK: - [9].
/// each title message comes from a user that created this title
/// (i.e when entered group), so instead of checking each message of group,
/// we can check messages if they are title type, and from them grab sender ID
/// and see if we have this sender (user) locally, to display their avatar along the message

//MARK: - [10].
/// IMPORTANT: Keep this case order for iteration on image creation
/// For more info see how 'createImageSamples' function, from ImageSampleRepository, works
///
//MARK: - [11].
/// When user B (the one that is not self) removes chat, it will become invalid,
/// however listener of messages will still receive removed messages.
/// In this case, we dont need to perform any updates with received messages.

//MARK: - [12].
/// If message seen status was updated locally during network off,
/// we should not just add remote (firestore) message to realm
/// because it will override it and message will be set to seen status false, again
/// So we update firestore message seen status before adding to realm

//MARK: - [13]
/// During pagination, the visible cell's relative offset is preserved while
/// older rows are inserted above it, so seen-status updates are ignored until
/// the snapshot has finished applying.

//MARK: - [14]
///
/// Because render of animations can still be in process,
/// we need to queue destruction of animations on actor (StickerAnimationManager) where render takes place.
/// This way animations will be destroyed only after final render will come to it's end.
///

//MARK: - [15]
///
/// KeyboardService is used only to get the height of the keyboard from current device that the app is running on.
/// Explanation: keyboard notifications can be triggered multiple times per show/hidde action, so the height is tracked
/// from keyboardWillChangeFrameNotification's keyboardFrameEndUserInfoKey - the final frame of each transition.
/// The frame is refreshed on every change (emoji pickers, input mode switches, hardware / floating keyboards change the
/// keyboard's height while it is visible), and consumers call update(from:) right before reading the height, since
/// observer callback order for the same notification is not guaranteed.

//MARK: - [16]
//
/// Pagination preserves the visible cell's relative offset after new rows or
/// sections are inserted above the current viewport.
///

//MARK: - [17]
//
// Reference: skeletonView requires for estimatedRowHeight to have a value
// so we set it to work, and disable after,
// to prevent other glitch related to rows when adding reaction

//MARK: - [18]
//
///  In a scenario where user scrolls fast through table view of messages,
///  debouncing for a period of time will save us from firing of sink block 
///  each time the "updatedMessages" array is changed. That way, minimizing the initiation of message update processing
///

//MARK: - [20]
//
/// The unseen counter should not update before message is fully ready to be displayed,
/// so we delay counter setup and use dispatchGroup in case recent message is still in process.
/// That way counter and message (text,image) will be set in sync, without delays

//MARK: - [21]
//
/// We should leave recent message update to chat room if it is opened, but we still want to update the recentMessage variable and trigger cell UI update,
/// so we call processNewRecentMessage recursively until realm is not refreshed and see added recent message form chat room
///

/////MARK: - [22]
//
// Priority is set in order to restrict resizing of arranged views, while container is animated.
// For example : text size changed, reaction was added, replyToMessage view was removed etc.
// All this things will result in container bounds change,
// so we prevent arranged views, on constraints update, to be resized


/////MARK: - [23]
//
/// This is an optimisation for fast scroll, the WaveformScrubber view creation is expensive,
/// and during fast scroll, like for example when tapping on scrollToBottom button and having table view
/// full of voice messages, the scroll animation will be a bit glitchy.
/// So task is created to delay setup and achive butter smooth scroll effect

//MARK: - [24]
//
/// Supabase storage buckets are public because the app authenticates with Firebase Auth,
/// which Supabase RLS cannot identify. The 'chatupp' bucket policies grant the anon role
/// full access (select/insert/update/delete) scoped to bucket_id = 'chatupp'.
/// A SELECT policy is required not only for listing but for any overwrite (upsert/update)
/// and delete, since those use INSERT..ON CONFLICT / internal lookups that RLS denies
/// without SELECT visibility. The anon key is a publishable (public) key;
/// the service-role key must never be embedded in the app.

//MARK: - [25]
/// Every whitespace-separated search word must be a prefix of a word in the field
/// (case-insensitive). E.g. "nino bro" matches "avirgio nino brown".
/// A word starts either at the beginning of the name (startsWith) or right after
/// a space (stringContains " word"). Plain string functions are used because
/// Firestore's server-side regex validator rejects some RE2 constructs.

//MARK: - [26]
/// if last seen is fetched from Realtime database, it will be of type double
/// if from Firestore it will be of type Date

//MARK: - [27]
//
/// PendingMessageSyncService retry pipeline starts with a server-existence check
/// (getDocument(source: .server)). Firestore persists writes offline by default and
/// replays them itself, so a message can already be delivered when our retry runs
/// (e.g. NWPathMonitor reported "satisfied" while the server was unreachable).
/// Message doc and recent-message update are idempotent (same doc id / same values),
/// but the unseen counter uses FieldValue.increment, which would double-count if
/// re-applied — hence counters are only updated when the message was not yet on the server.

//MARK: - [28]
//
/// Pending message media retry: ImageSampleRepository derives the small/medium
/// cache/upload paths by inserting "_small"/"_medium" before the extension of the
/// original path stored on Message.imagePath. Re-deriving them lets retries re-upload
/// all cached variants after app restart without keeping the in-memory sample repository.

//MARK: - [29]
///
/// The removed-messages checker ([6]) compares local message ids with remote ones,
/// but messages queued in PendingMessageSyncService are intentionally absent from
/// remote until delivery, so they are excluded from the check — otherwise reopening
/// the chat while offline deletes them from realm after the checker's debounce,
/// and the pending queue then drops them as unrecoverable.

//MARK: - [30]
///
/// Inserted rows fade from alpha 0 to 1 over the existing entrance (the
/// reveal slide, or the scroll flight when the row lands below the
/// viewport); the date pill of a brand-new section fades in the same way.
/// Never touch the header VIEW's alpha for this - UITableView's
/// floating-header machinery resets it (see
/// `SectionDateHeaderView.setDatePillVisible`); `willDisplay` resets every
/// recycled cell back to alpha 1.
///
/// Fresh (empty) chat bug: the first message took the scroll-flight path
/// because, with the keyboard up, the new cell sits below
/// `visibleBottomY`. The flight target was computed under the stale
/// flexible top inset, so it barely moved; the inset then snapped to its
/// final value inside `settleScrollAtNewestMessage` after the flight -
/// the date header stayed at its initial position during the animation
/// and jumped to its resting position afterwards. Short content
/// (contentSize <= available height) now always takes the reveal path,
/// where the inset shrink, offset glide, cell slide/fade and header
/// entrance animate together in one block, as a pure transform/alpha
/// glide: the final inset+offset geometry is landed BEFORE the animation
/// (same runloop turn), existing rows glide up by transform from their
/// captured pre-landing visual positions, and the new cell belongs to the
/// same motion. Animating `contentInset`/`contentOffset` themselves made
/// the date header launch from its pre-landing position near the bottom
/// edge and fly to its resting spot detached from the sliding message.
/// The header carries the cell's slide translation on top of its scale -
/// `scale.concatenating(translation)`: concatenating in the other order
/// scales the translation itself to 10%, re-creating the detached flight.
/// For an EXISTING section the pill must glide via the label's own
/// transform (`setDateLabelVerticalOffset`), not the header view's: the
/// table's header layout pass resets the header view's transform/alpha on
/// every pass, so a transform on the header snapped back to the resting
/// position on the first layout pass of the animation - the pill jumped
/// while the rows glided. The label (content) is untouched by that pass.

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
/// Gate applies in both branches; the scroll-to-bottom branch previously left it open, letting
/// forced pagination prepend mid-scroll and shift the table.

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
/// Extra: Realm participant count lags chats-list sync; on cold start a stale-low count would
/// anchor the listener at Realm's newest saved message, bulk-delivering the unseen backlog instead
/// of paginating. Attach only when the loaded window's last message equals Realm's newest saved.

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
/// ChatRoom specifics: capture anchored-at-bottom BEFORE the apply (arriving rows below the
/// viewport erase bottom-offset evidence afterward); .top gap-fills are excluded (own offset
/// compensation). Send path: entrance is owned entirely by animateNewestCellInsertion; an animated
/// insert at resting offset lands mid-screen, not pinned above the input bar. Local pagination
/// only: the 0-duration animated apply preserves scroll momentum (a non-animated apply stalls like
/// reloadData); shift offset by the anchor-cell rect delta, never the contentSize delta (pre-apply
/// estimates can collapse by thousands of points, clamping the viewport to the top). Remote
/// pagination only: the 0-duration wrapper does NOT reliably suppress UIKit's implicit scroll here;
/// only a CATransaction with disabled actions did; correct the offset inside the apply completion
/// from the anchor's new rect.

//MARK: - [17]
//
// Reference: skeletonView requires for estimatedRowHeight to have a value
// so we set it to work, and disable after,
// to prevent other glitch related to rows when adding reaction
/// Skeleton rowCount = max(8, ceil(height/50)) fills the viewport at SkeletonView's 50pt estimated
/// row height.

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
/// Also applies to nickname, not only name: "n"/"la" match "Navier Lago", but "v"/"go"/"vie" do
/// not.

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
/// Pill rules: a pill at its section's own start is always visible; a pill pinned over the viewport
/// top is visible only while scrolling and fades at rest; apply visibility to the header's content,
/// not the header view. willDisplayHeaderView/toggleSectionHeaderVisibility reconciliations during
/// insertion layout passes must not override an in-progress pill fade, else the pill snaps to
/// resting alpha.

//MARK: - [31].
/// Standard (non-inverted) table: row/section 0 is the OLDEST message, last row newest; table
/// pinned full-screen, input bar overlays its bottom edge. Bottom insets (not inversion) keep the
/// newest visible; do not assume flipped geometry.

//MARK: - [32].
/// Feed each message's last self-sized height back as its estimate. Without it every apply
/// re-estimates off-screen rows from static guesses, contentSize swings hundreds of points per
/// update, and the offset drifts off the bottom anchor.

//MARK: - [33].
/// Run finalizeConversationSetup() at most once: the debounced status subscription and
/// viewDidLayoutSubviews can both observe .finished. Re-running re-applies the snapshot and
/// re-scrolls (table shifts back and forth on open).

//MARK: - [34].
/// Set only after setupController() completes. viewDidLayoutSubviews can fire mid-setup via a
/// forced layoutIfNeeded with a fresh chat already .finished; without this guard
/// finalizeConversationSetup runs before dataSourceManager exists.

//MARK: - [35].
/// Initial landing targets estimated heights; real self-sized heights then cascade in over
/// following frames, moving contentSize hundreds of points. UIKit compensation strands the viewport
/// off its anchor (newest cut below fold), so re-land on the anchor on every offset change until
/// stable.

//MARK: - [36].
/// Reveal/bottom-flight only when anchored at the bottom. UIKit visibility also counts cells under
/// the input bar, so the anchored check must use the actual visible bottom; otherwise a slightly
/// scrolled-up user teleports to bottom on every remote arrival.

//MARK: - [37].
/// Entrance flow owns the flexible top-inset shrink (lands in settleScrollAtNewestMessage).
/// Shrinking here while resting on the old larger inset pushes the minimum offset above the current
/// offset; next layout clamps instantly (un-animated upward jump before the entrance).

//MARK: - [38].
/// Keyboard frame changes while already up (emoji picker, input-mode switch, hardware/floating
/// keyboard) do not reliably re-fire keyboardWillShow. Re-align bar/bottom padding here with the
/// keyboard animation; pure shows stay with keyboardWillShow, which fires after this.

//MARK: - [39].
/// Chat deleted remotely while room is open: tear the room down before local chat data removal,
/// otherwise accesses to invalidated Realm objects crash.

//MARK: - [40].
/// Badge reveal uses cross-dissolve, not opacity animation: a visual-effect view under group
/// opacity <1 renders blank, wiping the button's glass background.

//MARK: - [41].
/// Never remove rows via an animated diffable apply: removal vs flexible-top-inset update
/// (contentSize shrink) land in indeterminate order, leaving final offset wrong and survivors'
/// shift unpredictable. Apply instantly, land inset/offset deterministically, glide survivors from
/// pre-removal positions.

//MARK: - [42].
/// Flight target is computed once from a contentSize still containing estimates for rows skipped
/// mid-scroll. As the flight loads cells, real heights move the true bottom but setContentOffset
/// never re-targets, ending short; re-land via settleScrollAtNewestMessage on completion.

//MARK: - [43].
/// Drive the flight offset frame-by-frame via CADisplayLink, not UIView.animate + layoutIfNeeded:
/// inside an animation context cells' own layout animates too, and messages scrolled in mid-flight
/// appeared with invisible content.

//MARK: - [44].
/// Short content pins to the bottom above the input bar via a flexible TOP inset (empty space
/// above). Minimum offset then equals bottomOffsetY, so all scroll/landing/keyboard anchoring works
/// unchanged.

//MARK: - [45].
/// Bring the bottom inset to the collapsed bar height inside the same 0.15s animation as the bar
/// collapse, resetting offset to its pre-clamp value in the same transaction. The inset alone makes
/// the scroll view clamp the bottom-anchored offset instantly (content jump).

//MARK: - [46].
/// Defer the whole insertion (snapshot apply + reveal) until the 0.15s input-collapse settles:
/// collapse moves the table while a reveal runs and the animations fight over offset (message pops
/// to final). Applying earlier displays the row at its resting spot during collapse layouts before
/// the delayed reveal can slide it.

//MARK: - [47].
/// Scrolled-away sender flight: wait out the ~0.3s input-header dismissal (animates insets/offset
/// itself), and use native setContentOffset(animated:), not a UIView glide. A UIView offset is raw
/// CA interpolation never re-clamped: estimates resolving mid-flight slide past the true end and
/// cells render blank. Native scroll clamps/loads like a user scroll; then re-land on the true
/// bottom.

//MARK: - [48].
/// Capture offset before changing the inset: changing the inset makes the scroll view clamp its
/// out-of-range (bottom-resting) offset itself, so the delta must apply to the pre-clamp offset or
/// it applies twice.

//MARK: - [49].
/// No forced layout after inset/offset model changes: the input bar is already laid out by
/// changes() under pre-animation values. Layout here tiles the table for the final offset and
/// evicts leaving cells; the vacating top region renders blank during the animation.

//MARK: - [50].
/// Send path already collapsed the input bar and adjusted the table immediately; the later
/// debounced pipeline event for the same change must not re-run (its inset/offset shift would apply
/// a second time).

//MARK: - [51].
/// Per-type estimates with automaticDimension: off-screen rows estimate ~44pt until displayed, but
/// stickers are really ~191pt (fixed size, give the real number; audio fixed too). Undercounting
/// the newest block opened the room offset above the newest. Image estimates are deliberately
/// generous: over-estimate clamps on arrival, under-estimate lands short with a visible jump.

//MARK: - [52].
/// Sticker start/stop is driven purely by willDisplay/didEndDisplaying (FrameTicker), so it must
/// run even under the initial-load gate, otherwise a sticker visible right after open never
/// registers and stays blank until scrolled off and back.

//MARK: - [53].
/// Terminate prefill on loaded-message total, not cluster count: same-day pages land in existing
/// clusters, so a cluster-count bound never triggers and prefill loops until the whole local store
/// is exhausted.

//MARK: - [54].
/// Ascending: index 0 oldest, last newest; thresholds sit 6 items from each edge so paging is
/// requested before the edge cell becomes visible. Suppress until the user's first drag:
/// batch-apply layout passes display edge rows for measuring, firing both triggers and jumping the
/// viewport on open.

//MARK: - [55].
/// Single-flight local pagination: willDisplay spawns one task per edge cell; concurrent pages race
/// snapshot applies + offset corrections, drifting the viewport. Drop triggers while a chain is in
/// flight; the next edge display re-triggers if more is needed.

//MARK: - [56].
/// Chain while parked at the bottom: a page inserting above the viewport does not re-fire
/// willDisplay for bottom cells that stayed displayed, stalling the next chunk. Continue the chain
/// (async hop so the single-flight guard resets).

//MARK: - [57].
/// Hard-bound the catch-up loop at 40 pages (~50 messages/page): recentMessageID keeps moving as
/// new messages arrive during the fetch, so the caught-up check alone may never stop the loop.

//MARK: - [58].
/// A touch that starts scrolling must tear down the press pipeline here: UIKit may silently fail
/// the long-press for pre-threshold movement (no ended/failed/cancelled, no touch cancellation), so
/// onTouchUp cannot restore the bubble, which stayed pressed-in mid-sink while the table scrolled.
/// No-op when no press is active.

//MARK: - [59].
/// A drag-to-reply that seized the touch must always beat the preview: once the finger moves
/// sideways the press pipeline is torn down (handleTablePan .began), so the hold must never
/// escalate to preview mid-drag, even for a slow drag still under the pan threshold when the hold
/// trips.

//MARK: - [60].
/// A touch landing while the table scrolls (drag/deceleration) belongs to the scroll: start no
/// press pipeline or the bubble sticks pressed-in. Deliberately do not check isTracking (every
/// fresh/legitimate touch tracks from the first moment); only an actual scroll blocks.

//MARK: - [61].
/// Check MessageEventCell before generic TargetPreviewable: event cells also conform, so checking
/// the protocol first shadowed that branch and title messages offered the sender only Delete.

//MARK: - [62].
/// Drag takeover tears down the pending/running press-in sink and springs the bubble back while the
/// cell follows the finger (restore animates the bubble's transform, the drag moves the cell's
/// center: concurrent, in sync). Restore clears pressedBubbleSource and the dragableCell guard
/// makes the preview unreachable after a drag begins.

//MARK: - [63].
/// Allow simultaneous recognition for the table long-press with SwiftUI voice controls (play
/// button, waveform): without it, a control claiming the touch fails the long-press instantly
/// (preview never starts, press feedback stuck). Keep pans exclusive so scroll/scrub still own the
/// touch.

//MARK: - [64].
/// Delay recorder start by 0.1s after the haptic feedback; without the delay the haptic does not
/// fire.

//MARK: - [65].
/// Remote update must span the scanned range, not the updated count: the group query has no unseen
/// filter, so updating only newly-seen would skip already-seen newer messages, leaving unseen
/// holes.

//MARK: - [66].
/// No early break on first seen: an older unseen hole below newer seen messages would otherwise
/// stay unseen forever.

//MARK: - [67].
/// Local is already marked seen, so a failed remote write would never be retried by future local
/// syncs; retry before giving up.

//MARK: - [68].
/// Skip already-clustered ids: offline-sent messages re-delivered when the network returns must not
/// be inserted into the conversation a second time.

//MARK: - [69].
/// Fetch the adjacent chunk ascending from the loaded slice toward newest. Descending from newest
/// preloads the bottom chunk, forcing mid-scroll inserts above the viewport and teleporting the
/// offset.

//MARK: - [70].
/// Anchor the next page at the ascending frontier (newest contiguously loaded message), not
/// clusters.last: live arrivals above the frontier would skip the still-unloaded range below them.
/// Nil frontier = chain complete.

//MARK: - [71].
/// Chain is complete only when clusters.last is recent AND no frontier points at an unloaded range
/// below it: live recent delivery alone would stop pagination/badge, stranding the middle chunk.

//MARK: - [72].
/// Fresh conversation must mark setup finished immediately; otherwise finalize/bottom-anchor never
/// runs and the first message sent without the keyboard lands at the table top.

//MARK: - [73].
/// Drop remotely-deleted preview messages before persisting: post-join listeners never emit
/// removals for already-gone docs, leaving ghost messages only this user sees.

//MARK: - [74].
/// Detached Task spans awaits during which the live message may be deleted from Realm
/// (thread-confined): reading its fields traps Object has been deleted. Capture values up front and
/// freeze them for Firestore.

//MARK: - [75].
/// Divider is removed only when all its tracked messages are deleted: seen status is unusable for
/// this because messages are marked seen while the room is open, yet the divider must stay.

//MARK: - [76].
/// Stale high remote unseen counter forces remote init on every open, disables local pagination and
/// drops recent from the initial load. Verify remotely and reset to the local count; skip groups
/// (seenBy, no single check).

//MARK: - [77].
/// Seed both ascending frontiers at the newest contiguously loaded message; without it later pages
/// anchor at clusters.last/recent and the unloaded middle chunk becomes unreachable this session.

//MARK: - [78].
/// Verify the whole local page against remote successors of the anchor before trusting a
/// chain-complete claim: a gapped list jumps the missing chunk past the frontier, making it
/// unreachable (a head-only check passes on a tail jump).

//MARK: - [79].
/// Older-page anchor must skip the Unseen divider cell (not a message) to the first real message;
/// anchoring there bails to remote pagination despite older local messages existing.

//MARK: - [80].
/// Removed+added in the same batch = Firestore limit-window move, not a deletion: handling the
/// removal alone deletes live messages from clusters/Realm and resets the scroll offset.

//MARK: - [81].
/// Private chats render no sender avatars: force-showing the survivor newest cell's avatar draws it
/// over the newest message (no avatar size reserved in private layout).

//MARK: - [82].
/// Defer the survivor update to batch end: an intermediate newest may be deleted later in the batch
/// and Realm-invalidated before an in-loop Task runs. Capture the final survivor's id/timestamp
/// values, never the live object.

//MARK: - [83].
/// fake_ID skips listening-from-a-message so the listener uses the current timestamp below instead.

//MARK: - [84].
/// Ascending layout: avatar goes on the newest message of a consecutive-sender group (compare
/// next); inverting puts it on the wrong message.

//MARK: - [85].
/// Ascending layout: sender name goes on the oldest message of a consecutive-sender group (compare
/// previous); inverting puts it on the wrong message.

//MARK: - [86].
/// Fixed height (170pt + top 6 / bottom 12 margins + 3pt gap) must be the exact row estimate; the
/// default ~44pt estimate-vs-real gap opened sticker-heavy chats offset above the bottom.

//MARK: - [87].
/// No width constraint here: adjustStickerAlignment owns the width; an extra constraint conflicts
/// and breaks alignment.

//MARK: - [88].
/// Seen-status only swaps the icon (mark width reserved, height fixed): apply immediately with no
/// 1s edited delay and no onRelayoutNeeded, else cached row heights/content size desync.

//MARK: - [89].
/// setupBackgroundSelectionView is required for proper selection highlight with
/// UIMenuContextConfiguration on the table.

//MARK: - [90].
/// Layout via performWithoutAnimation hides cell-resize animation on keyboard show/hide and other
/// contentOffset changes.

//MARK: - [91].
/// Skeleton width derives from row + per-open seed, not cell instance: the reuse pool redeploys the
/// cell to another row, and an instance-drawn width would reappear at the wrong row.

//MARK: - [92].
/// Wrap the bar-width change in a CATransaction disabling actions: during reload it can join the
/// current CA transaction and visibly glide instead of swapping instantly.

//MARK: - [93].
/// Reserve double-check width (wider than single) so a seen change cannot alter bubble height; an
/// in-cell height change desyncs the table's cached row heights/content size.

//MARK: - [94].
/// Group-preview referenced messages are never Realm-persisted (non-member, no conversation to save
/// into); keep the in-memory store or reply views cannot resolve them.

//MARK: - [95].
/// The message may be added to Realm after this object was initiated: check and delay/retry the
/// observer, else its updates are missed.

//MARK: - [96].
/// Cap observer retries: non-member group messages never persist locally, so an uncapped retry
/// loops forever.

//MARK: - [97].
/// Unmanaged referenced messages (group preview) never emit Realm notifications; guard realm !=
/// nil, there is nothing to observe.

//MARK: - [98].
/// Override suppresses implicit layer animation on bounds/position so message text does not
/// stretch/shrink when the label size changes.

//MARK: - [99].
/// Compensate alignment-rect insets by subtracting (negative insets); flipping the sign mis-sizes
/// intrinsicContentSize.

//MARK: - [100].
/// Scrub-begin callback fires before the seek so the owner reverts the press-in: scrubbing/rewind
/// must win over the message preview.

//MARK: - [101].
/// Play-button square tap only toggles playback: press-in feedback must never start there; the hold
/// still long-presses into preview.

//MARK: - [102].
/// Use real diffable skeleton rows, not the SkeletonView wrapper: the wrapper reloads the whole
/// table on swizzled traitCollectionDidChange and reuse cells land in different rows (bars reset
/// sizes); stable rows give empty no-op diffs.

//MARK: - [103].
/// Explicit UIView.animate on purpose: implicit CATransaction animations are suppressed inside
/// UIKit's scroll-event transaction (delegate callbacks run with layer actions disabled),
/// collapsing the fade to an instant jump.

//MARK: - [104].
/// Builder is owned only by the overlay and torn down with the presenter on dismissal, breaking the
/// sole builder-to-closure-to-builder cycle; a [weak self] capture is therefore always nil when
/// delayed work runs, as the builder deallocates right after the menu is built.

//MARK: - [105].
/// TODO known gap: also delete locally when the network is off (currently only the Firestore delete
/// runs).

//MARK: - [106].
/// Keep previous results visible until the new search concludes, so the list never flashes No users
/// found mid-search.

//MARK: - [107].
/// Capture existing participant IDs before the Realm chat is mutated with the new participants,
/// otherwise the pre-add set is lost.

//MARK: - [108].
/// Groups created before the creator was stored in admins are instead recognised by the
/// created-a-new-group title-message sender.

//MARK: - [109].
/// iOS 26.0/26.1 logs unsatisfiable constraints for system bar-button items (fixed in 26.2), so use
/// a custom view for the share button.

//MARK: - [110].
/// Hit-test override allows touches on subviews visually outside this view's frame; default hit
/// testing would drop them.

//MARK: - [111].
/// Because the text view's height-constraint priority is .required, UITextView will not auto-grow
/// on new lines; height must be calculated manually via calculateTextViewFrameSize.

//MARK: - [112].
/// Line count derives from content height alone (vertical insets excluded) and is rounded, so
/// sub-pixel sizeThatFits deviations cannot shift the count.

//MARK: - [113].
/// The 0.1s delay keeps the height animation aligned with the debounced table adjustment while
/// typing; the send path collapses without it.

//MARK: - [114].
/// Rows are intentionally plain views, not controls: selection is gesture-driven at card level so
/// the finger may slide across rows while pressed, like a system context menu.

//MARK: - [115].
/// .center renders the symbol at its configured point size; .scaleAspectFit upscales smaller glyphs
/// back to slot size, hiding pointSize changes.

//MARK: - [116].
/// Leading/trailing inset is tuned by eye, not geometric equality (22.8): SF Symbol glyphs and text
/// caps do not fill their layout boxes, so equality still reads optically short.

//MARK: - [117].
/// Rows must live inside the effect view's contentView (UIKit's sanctioned hierarchy) so
/// interactive glass and blurred material remain the touch-owning visual layer underneath the rows.

//MARK: - [118].
/// UILongPressGestureRecognizer reports .began only after the hold duration completes, too late for
/// press-in feedback; this subclass reports touch-down immediately so the bubble shrinks while the
/// finger is still down.

//MARK: - [119].
/// Fingers-leaving-surface is the only signal guaranteed for every ended press, including
/// sub-threshold presses UIKit may silently fail without delivering .ended/.failed/.cancelled.

//MARK: - [120].
/// Since iOS 17 the keyboard renders out-of-process at window level 1e7+1, so no app window can
/// composite above it; host the overlay inside UIRemoteKeyboardWindow as a subview at top
/// z-position. If that window is unlocatable (not yet shown / exotic OS), resign first responder
/// and drive the blur with the system's keyboard-dismiss duration/curve, restoring the keyboard
/// after the reveal.

//MARK: - [121].
/// Full-size snapshot captured at touch-down, before the press-in shrink; when supplied, initiation
/// skips synchronous capture so the flight starts the instant the hold trips, with no dead wait.

//MARK: - [122].
/// Keyboard presence is tracked process-wide by KeyboardWindowLocator because this transient
/// presenter cannot observe the show notification in time.

//MARK: - [123].
/// Fallback capture (no touch-down snapshot): the source may be mid press-in shrink, so reset its
/// transform around the synchronous capture then restore it; the reset can flash full size, hence
/// pre-capture is preferred.

//MARK: - [124].
/// The copy sits pixel-for-pixel over the source, so the original stays dark/empty-slotted for the
/// whole session and only reappears at dismissal landing, where the copy lands exactly on its slot
/// first, making the crossfade invisible.

//MARK: - [125].
/// A view's frame derives from bounds+center+transform: with press-in shrink active, frame/convert
/// come out ~10% scaled and the preview runs pressed-in, then jumps at reveal. Only center plus
/// untransformed bounds size are transform-immune; rebuild the true frame from those.

//MARK: - [126].
/// Bug hardening: freeze any residual layer animation on the outgoing copy and pin it to full-size
/// identity, so fly-back is purely positional and can never reintroduce a size change whenever
/// dismissal fires.

//MARK: - [127].
/// Fly-back is center-only: mutating frame under any active transform rewrites bounds and
/// reintroduces the size change. The landing slot also moves during exit (Reply/Edit raise
/// header/keyboard/text view, animating table offset), so the flight is driven per-frame toward the
/// origin plus the source's live shift, then stays pinned to it.

//MARK: - [128].
/// Source center is read through presentation layers (animated mid-flight values, not final model
/// values) and converted via window coordinates because the overlay may live in the keyboard
/// window, not the table's window; nil when the source is offscreen.

//MARK: - [129].
/// Tall bubbles (~250-320pt) make panel+bubble+menu taller than the visible band (worse with
/// keyboard up), leaving the clamp no valid range; old code only assigned inside the fit check so
/// these never flew up and the menu ran off-screen. Center in the band instead: bubble/panel stay
/// onscreen, menu overflows over input bar/keyboard which the overlay covers anyway.

//MARK: - [130].
/// Overlay must sit above the navigation bar, which lives in the nav controller's hierarchy outside
/// rootView; hosting blur in a window covers the whole screen while preserving rootView's
/// coordinate space for all landed-frame math.

//MARK: - [131].
/// Top sibling z-position keeps the overlay above the keyboard's own views; the keyboard window may
/// carry its own traits, so mirror the app's current style or blur material/SwiftUI hosts read the
/// wrong traits.

//MARK: - [132].
/// Entrance is driven off the keyboard's own dismissal: a one-shot keyboardWillHide captures the
/// exact duration/curve, first responder resigns, entrance starts from the notification; defaults
/// take over when it cannot arrive (no keyboard, or iOS 17+ async posting completing after the
/// fallback threshold).

//MARK: - [133].
/// Flight moves center only: setting frame under the pressed transform makes UIKit divide the
/// requested size by the active scale (301 to 327pt, ~+8.7%), inflating bounds permanently. Size
/// lives in bounds, set once from the true origin size, never changed again.

//MARK: - [134].
/// Copy expansion must use a non-overshooting spring (damping 1.0): elastic damping pops past 1.0
/// visibly and its residual motion settling during early dismissal reads as press-in animation
/// happening again on fly-home.

//MARK: - [135].
/// Keyboard is returned to the text field only after the reveal completes (bubble lands, blur
/// dissolves, then keyboard rises); this runs before onFinished because that drops the presenter's
/// last strong reference.

//MARK: - [136].
/// afterScreenUpdates:false snapshots the last committed state cheaply (touch-down, idle identity
/// transform); true waits for pending updates on the fallback path where the caller resets/restores
/// transform around the call.

//MARK: - [137].
/// Taps on the menu card belong to the card's drag-select tracker (press, slide, lift to select);
/// the backdrop dismiss-tap must therefore not receive touches inside the card.

//MARK: - [138].
/// Reactions of messages never persisted locally (e.g. a group the user is not a member of) are
/// unmanaged and cannot be frozen.

//MARK: - [139].
/// On iOS 26, scroll views under a bar automatically get a scroll-edge-effect dimming content below
/// the nav bar; it occupies the date-pill slot and reads as leftover glow/shadow behind the hidden
/// header, so it is turned off.

//MARK: - [140].
/// Symmetric vertical insets center a single line and make 1-line sizeThatFits height equal the
/// height constraint, so collapsing to one line restores the original height instead of shrinking
/// below it.

//MARK: - [141].
/// Start with a real-sized frame: setInputBarParametersVisibility forces layout from viewDidLoad,
/// before the nav stack sizes the view, and a zero-width frame makes greeting/input-bar insets
/// unsatisfiable (Auto Layout warnings).

//MARK: - [142].
/// On iOS 26+ glass buttons manage their own capsule shape; a manual layer.cornerRadius breaks
/// glass rendering, so corner radius is applied only on older OS versions.

//MARK: - [143].
/// Retire rather than release sticker panels while the table scrolls: nil-ing cascades ~12
/// cell/ThorVG deallocs synchronously on the main thread in the dismissal frame, hitching a
/// still-decelerating table. Panels are kept off-hierarchy until scroll settles (scroll-end
/// callbacks, which a user scroll always ends in), then dealloc harmlessly at idle.

//MARK: - [144].
/// Trailing-button icon derives from actual presentation, not the last optimistic tap toggle, and
/// is refreshed at keyboard show/hide settle points so stale async writers (e.g. a debounced
/// didBeginEditing sink) cannot desync it from what is presented.

//MARK: - [145].
/// If greeting is already at target (e.g. keyboardWillShow during a sticker-to-keyboard swap, panel
/// already raised it), skip the redundant 0.3s animation + root-wide layoutIfNeeded inside the
/// transition; mid-scroll that layout is a dropped frame.

//MARK: - [146].
/// 0.15 mirrors the text view's own height-change animation; the layout pass must run inside the
/// animation block, otherwise the constraint change applies later and the view just jumps.

//MARK: - [147].
/// Visibility managed with isHidden only: glass controls never render Liquid Glass under layer
/// opacity <1 or while it animates, leaving them stuck in the flat fallback look after the join
/// transition.

//MARK: - [148].
/// Bring the attached panel up explicitly instead of relying on keyboardWillHide: a fast tap back
/// superseding an in-flight keyboard show can lose/coalesce that notification, leaving the panel
/// below root or mid slide-down with nothing presented.

//MARK: - [149].
/// Panel appearing over the dismissing keyboard starts below rootView so keyboardWillHide slides it
/// up in step with the keyboard's dismiss animation; from rest (not first responder) no pre-offset,
/// the input bar's rise already reveals it.

//MARK: - [150].
/// No delayed sticker removal: keyboardWillShow slides the panel down and removes it in animation
/// completion; a delayed unconditional removal would kill a panel the user quickly tapped back
/// within that second.

//MARK: - [151].
/// Forced layout runs before table inset/offset are shifted: it gives the bottom-inset update the
/// header's real laid-out height, and avoids tiling the table for the final offset, which would
/// evict still-leaving cells and blank them during the animation.

//MARK: - [152].
/// Text view lives inside the glass effect view's contentView so touches reach interactive glass; a
/// sibling view on top would swallow them and the glass would never react.

//MARK: - [153].
/// Pause per-cell FrameTicker rendering (without touching hierarchy) while the panel animates away,
/// so a dozen 60fps lottie renders ending in main-thread layer commits do not compete with keyboard
/// presentation or a decelerating table; the panel is discarded after dismissal so no resume is
/// needed.

//MARK: - [154].
/// iOS 26 adds a background to the toolbar; configureToolbar sets it clear.

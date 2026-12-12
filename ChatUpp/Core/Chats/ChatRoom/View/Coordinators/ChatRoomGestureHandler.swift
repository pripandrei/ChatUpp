//
//  ChatRoomGestureHandler.swift
//  ChatUpp
//

import UIKit

/// Owns table gestures: press-feedback + long-press message menu and
/// swipe-left-to-reply dragging.
final class ChatRoomGestureHandler: NSObject, UIGestureRecognizerDelegate
{
    private let rootView: ChatRoomRootView
    private let viewModel: ChatRoomViewModel
    weak var messageComposer: ChatRoomMessageComposer?
    weak var layoutCoordinator: ChatRoomLayoutCoordinator?

    var messageMenuPresenter: MessageMenuPresenter?
    private weak var pressedBubbleContainer: UIView?
    private var pressedBubbleSource: PressedMessageSource?
    private var pendingPressInWork: DispatchWorkItem?
    private var pendingPreviewCapture: UIImage?

    private var dragableCell: MessageCellDragable?
    private var draggingCellOriginalCenter: CGPoint = .zero
    private var hapticWasInitiated: Bool = false

    init(rootView: ChatRoomRootView, viewModel: ChatRoomViewModel)
    {
        self.rootView = rootView
        self.viewModel = viewModel
    }

    func addGestureToTableView()
    {
        let panGesture = UIPanGestureRecognizer(target: self, action: #selector(handleTablePan))
        panGesture.delegate = self

        let longPressGesture = PressFeedbackLongPressRecognizer(
            target: self, action: #selector(handleTableLongPress))
        longPressGesture.delegate = self
        longPressGesture.minimumPressDuration = 0.45
        longPressGesture.onTouchDown = { [weak self, weak gesture = longPressGesture] in
            guard let self, let gesture else { return }
            self.handlePressDown(at: gesture.location(in: self.rootView.tableView))
        }
        longPressGesture.onTouchUp = { [weak self, weak gesture = longPressGesture] in
            guard let self, let gesture else { return }
            guard self.messageMenuPresenter == nil else { return }
            self.restorePressedCell()
        }

        let tapGesture = UITapGestureRecognizer(target: layoutCoordinator, action: #selector(ChatRoomLayoutCoordinator.dismissInputBarView))

        tapGesture.delegate = self
        tapGesture.cancelsTouchesInView = false

        rootView.tableView.addGestureRecognizer(panGesture)
        rootView.tableView.addGestureRecognizer(longPressGesture)
        rootView.tableView.backgroundView?.addGestureRecognizer(tapGesture)
    }

    func addGestureToCloseBtn()
    {
        let tapGesture = UITapGestureRecognizer(target: layoutCoordinator, action: #selector(ChatRoomLayoutCoordinator.closeInputBarHeaderView))
        rootView.inputBarHeader?.closeButton?.addGestureRecognizer(tapGesture)
    }

    private struct PressedMessageSource
    {
        let bubbleSourceView: UIView
        let optionGroups: [[MessageMenuOption]]
        let message: Message
    }

    @objc func handleTableLongPress(_ gesture: UILongPressGestureRecognizer)
    {
        switch gesture.state
        {
        case .began:
            // See FootNote.swift - [59]
            guard dragableCell == nil else
            {
                restorePressedCell()
                return
            }
            presentMessageMenu(at: gesture.location(in: rootView.tableView))
        case .ended, .cancelled, .failed:
            restorePressedCell()
        default:
            break
        }
    }

    func handlePressDown(at locationInTable: CGPoint)
    {
        // See FootNote.swift - [60]
        let table = rootView.tableView
        guard viewModel.shouldHideJoinGroupOption,
              messageMenuPresenter == nil,
              dragableCell == nil,
              !table.isDragging,
              !table.isDecelerating,
              let source = resolveMenuSource(at: locationInTable)
        else { return }

        pressedBubbleSource = source
        pressedBubbleContainer = source.bubbleSourceView

        guard !excludesPressFeedback(at: locationInTable) else { return }

        pendingPreviewCapture = MessageMenuPresenter.captureBubbleImage(
            from: source.bubbleSourceView,
            afterScreenUpdates: false)

        pendingPressInWork?.cancel()
        let pressInWork = DispatchWorkItem { [weak self] in
            self?.startPressInShrink()
        }
        pendingPressInWork = pressInWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: pressInWork)
    }

    func startPressInShrink()
    {
        guard messageMenuPresenter == nil,
              let source = pressedBubbleSource
        else { return }

        UIView.animate(withDuration: 0.6,
                       delay: 0,
                       usingSpringWithDamping: 0.85,
                       initialSpringVelocity: 0.1,
                       options: [.beginFromCurrentState])
        {
            source.bubbleSourceView.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
        }
    }

    func restorePressedCell()
    {
        pendingPressInWork?.cancel()
        pendingPressInWork = nil
        pressedBubbleSource = nil
        pendingPreviewCapture = nil
        guard let container = pressedBubbleContainer else { return }
        pressedBubbleContainer = nil
        UIView.animate(withDuration: 0.35,
                       delay: 0,
                       usingSpringWithDamping: 0.8,
                       initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState])
        {
            container.transform = .identity
        }
    }

    func presentMessageMenu(at locationInTable: CGPoint)
    {
        guard viewModel.shouldHideJoinGroupOption,
              messageMenuPresenter == nil,
              !rootView.tableView.isDragging,
              !rootView.tableView.isDecelerating,
              let source = pressedBubbleSource ?? resolveMenuSource(at: locationInTable)
        else
        {
            restorePressedCell()
            return
        }

        pressedBubbleContainer = nil
        pressedBubbleSource = nil
        pendingPressInWork?.cancel()
        pendingPressInWork = nil
        self.messageMenuPresenter = MessageMenuPresenter(
            rootView: self.rootView,
            message: source.message,
            bubbleSourceView: source.bubbleSourceView,
            optionGroups: source.optionGroups,
            preCapturedImage: pendingPreviewCapture,
            onReactionSelection: { [weak self] reactionEmoji in
                self?.viewModel.updateReactionInDataBase(reactionEmoji, from: source.message)
            },
            onFinished: { [weak self] in
                self?.messageMenuPresenter = nil
            }
        )
        pendingPreviewCapture = nil

        triggerHapticFeedback(style: .medium)
        messageMenuPresenter?.present()
    }

    func excludesPressFeedback(at locationInTable: CGPoint) -> Bool
    {
        let table = rootView.tableView
        guard let indexPath = table.indexPathForRow(at: locationInTable),
              let voiceCell = table.cellForRow(at: indexPath) as? VoiceMessageCell
        else { return false }
        return voiceCell.excludesPressFeedback(
            at: table.convert(locationInTable, to: voiceCell))
    }

    private func resolveMenuSource(
        at locationInTable: CGPoint
    ) -> PressedMessageSource?
    {
        let table = rootView.tableView
        guard let indexPath = table.indexPathForRow(at: locationInTable),
              let cell = table.cellForRow(at: indexPath)
        else { return nil }

        let menuBuilder = MessageMenuBuilder(
            viewModel: self.viewModel,
            rootView: self.rootView,
            cell: cell
        )
        { [weak self] actionOption in
            self?.messageComposer?.handleContextMenuSelectedAction(
                actionOption: actionOption
            )
        }

        // See FootNote.swift - [61]
        if let eventCell = cell as? MessageEventCell,
           let message = eventCell.cellViewModel.message
        {
            let tapLocationInCell = eventCell.contentView.convert(locationInTable, from: table)
            guard eventCell.contentContainer.frame.contains(tapLocationInCell) else { return nil }

            return PressedMessageSource(
                bubbleSourceView: eventCell.contentContainer,
                optionGroups: menuBuilder.buildMenuOptionGroups(event: message),
                message: message)
        }
        else if let messageCell = cell as? TargetPreviewable,
                let message = messageCell.cellViewModel.message
        {
            let tapLocationInCell = messageCell.contentView.convert(locationInTable, from: table)
            guard messageCell.contentContainer.frame.contains(tapLocationInCell) else { return nil }

            (messageCell as? VoiceMessageCell)?.onWaveformScrubBegan = { [weak self] in
                self?.restorePressedCell()
            }

            return PressedMessageSource(
                bubbleSourceView: messageCell.contentContainer,
                optionGroups: menuBuilder.buildMenuOptionGroups(message: message),
                message: message)
        }
        return nil
    }

    @objc func handleTablePan(_ gesture: UIPanGestureRecognizer)
    {
        let table = self.rootView.tableView
        let location = gesture.location(in: table)
        let translation = gesture.translation(in: table)
        
        var translationX = translation.x
        let dragTreshhold: CGFloat = 50.0
        let resistanceFactor: CGFloat = 0.30
        
        switch gesture.state
        {
        case .began:
            guard viewModel.shouldHideJoinGroupOption else { return }
            // See FootNote.swift - [62]
            guard messageMenuPresenter == nil else { return }
            guard let indexPath = table.indexPathForRow(at: location),
                  let dragableCell = table.cellForRow(at: indexPath) as? MessageCellDragable else {return}
            self.dragableCell = dragableCell
            self.draggingCellOriginalCenter = dragableCell.center
            restorePressedCell()
        case .changed:
            guard translation.x < 0 else {return}
            
            let absX = abs(translationX)
            
            if absX >= dragTreshhold
            {
                let excess = absX - dragTreshhold
                let resitance = excess * resistanceFactor
                translationX = -dragTreshhold - resitance
                if !hapticWasInitiated {
                    triggerHapticFeedback(style: .heavy)
                    self.hapticWasInitiated = true
                }
            }
            self.dragableCell?.center = CGPoint(
                x: draggingCellOriginalCenter.x + translationX,
                y: draggingCellOriginalCenter.y
            )
        case .cancelled, .ended:
            UIView.animate(withDuration: 0.25) {
                self.dragableCell?.center = self.draggingCellOriginalCenter
            }
            self.hapticWasInitiated = false
            
            if let dragableCell = self.dragableCell,
               translation.x < 0,
               abs(translationX) >= dragTreshhold
            {
                self.viewModel.currentlyReplyToMessageID = dragableCell.messageID
                self.messageComposer?.handleContextMenuSelectedAction(
                    actionOption: .reply(
                        senderName: dragableCell.messageSenderName,
                        text: dragableCell.messageText,
                        image: dragableCell.messageImage)
                )
            }
            
            self.dragableCell = nil
        default: break
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool
    {
        guard let panGesture = gestureRecognizer as? UIPanGestureRecognizer else {
            return true
        }
        
        guard viewModel.shouldHideJoinGroupOption else {
            return false
        }
        
        let translation = panGesture.translation(in: rootView.tableView)
        
        if abs(translation.x) <= abs(translation.y) {
            return false
        }
        
        let location = panGesture.location(in: rootView.tableView)
        guard let indexPath = rootView.tableView.indexPathForRow(at: location),
              let _ = rootView.tableView.cellForRow(at: indexPath) as? MessageCellDragable else {
            return false
        }
        
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool
    {
        guard gestureRecognizer is PressFeedbackLongPressRecognizer
                || otherGestureRecognizer is PressFeedbackLongPressRecognizer
        else { return false }

        return !(gestureRecognizer is UIPanGestureRecognizer)
            && !(otherGestureRecognizer is UIPanGestureRecognizer)
    }
}

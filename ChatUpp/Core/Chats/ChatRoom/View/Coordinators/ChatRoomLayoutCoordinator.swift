//
//  ChatRoomLayoutCoordinator.swift
//  ChatUpp
//

import UIKit
import Foundation

/// Owns everything that resizes the message table around the things that
/// obscure it: keyboard, sticker panel and the reply/edit input-bar header.
final class ChatRoomLayoutCoordinator
{
    private let rootView: ChatRoomRootView
    private let viewModel: ChatRoomViewModel
    private let inputMessageTextViewDelegate: InputBarTextViewDelegate
    var scrollCoordinator: ChatRoomScrollCoordinator!
    var gestureHandler: ChatRoomGestureHandler!

    var isKeyboardHidden: Bool = true
    private var pendingStickerToKeyboardRelayout: NSNotification?

    init(rootView: ChatRoomRootView, viewModel: ChatRoomViewModel, inputMessageTextViewDelegate: InputBarTextViewDelegate)
    {
        self.rootView = rootView
        self.viewModel = viewModel
        self.inputMessageTextViewDelegate = inputMessageTextViewDelegate
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func handleContentOffsetChange()
    {
        if rootView.messageTextView.isFirstResponder
        {
            rootView.messageTextView.resignFirstResponder()
            isKeyboardHidden = true
            updateTableLayoutAlongsideStickerPanel(obscuringHeight: stickerPanelHeight)
            {
                self.rootView.updateInputBarBottomConstraint(toSize: -self.stickerPanelHeight)
                self.rootView.setBottomTransitionGlowVisible(true)
            }
            return
        }

        if rootView.greetingView != nil
        {
            rootView.toggleGreetingViewPosition(up: true,
                                                  lineLift: greetingLineLift)
        }
        updateTableLayoutAlongsideStickerPanel(obscuringHeight: stickerPanelHeight)
        {
            self.rootView.updateInputBarBottomConstraint(toSize: -self.stickerPanelHeight)
            self.rootView.setBottomTransitionGlowVisible(true)
        }
    }

    func addKeyboardNotificationObservers()
    {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillShow),
            name: UIResponder.keyboardWillShowNotification,
            object: nil
        )
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardFrameWillChange),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillHide),
            name: UIResponder.keyboardWillHideNotification,
            object: nil
        )
    }

    @objc func keyboardWillShow(notification: NSNotification)
    {
        guard (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue != nil
        else { return }

        guard rootView.messageTextView.isFirstResponder else { return }

        rootView.reconcileTrailingItemIcon()

        // See FootNote.swift - [15]
        KeyboardService.shared.update(from: notification as Notification)
        isKeyboardHidden = false
        
        if rootView.greetingView != nil
        {
            self.rootView.toggleGreetingViewPosition(up: true,
                                                     lineLift: self.greetingLineLift)
        }

        if rootView.stickerCollectionView != nil
        {
            dismissStickerPanelAlongsideKeyboard(notification)

            guard abs(-rootView.inputBarBottomConstraint.constant - keyboardRiseHeight) > 0.5 else { return }

            let tableView = rootView.tableView
            guard !tableView.isTracking, !tableView.isDragging, !tableView.isDecelerating else
            {
                pendingStickerToKeyboardRelayout = notification
                return
            }
        }

        updateTableLayoutAlongsideKeyboard(notification) {
            self.rootView.updateInputBarBottomConstraint(toSize: -self.keyboardRiseHeight)
            self.rootView.setBottomTransitionGlowVisible(true)
        }
    }

    @objc func keyboardFrameWillChange(notification: NSNotification)
    {
        guard let endFrame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue,
              endFrame.minY < UIScreen.main.bounds.maxY
        else { return }
        
        guard !isKeyboardHidden,
              rootView.stickerCollectionView == nil,
              gestureHandler.messageMenuPresenter == nil,
              endFrame.height != KeyboardService.shared.keyboardHeight
        else { return }
        
        KeyboardService.shared.update(from: notification as Notification)
        
        updateTableLayoutAlongsideKeyboard(notification) {
            self.rootView.updateInputBarBottomConstraint(toSize: -self.keyboardRiseHeight)
        }
    }

    @objc func keyboardWillHide(notification: NSNotification)
    {
        guard (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue != nil
        else { return }

        pendingStickerToKeyboardRelayout = nil
        rootView.reconcileTrailingItemIcon()
        guard self.rootView.stickerCollectionView == nil else
        {
            if let stickerView = rootView.stickerCollectionView
            {
                stickerView.setRenderingPaused(false)
                let (duration, options) = keyboardAnimationParameters(from: notification)
                UIView.animate(withDuration: duration, delay: 0, options: options) {
                    stickerView.transform = .identity
                }
            }
            return
        }
        
        guard gestureHandler.messageMenuPresenter == nil else
        {
            let (duration, options) = keyboardAnimationParameters(from: notification)
            UIView.animate(withDuration: duration, delay: 0, options: options)
            {
                self.rootView.updateInputBarBottomConstraint(toSize: 0)
                self.rootView.layoutIfNeeded()
            }
            return
        }
        
        isKeyboardHidden = true
        
        if rootView.greetingView != nil
        {
            rootView.toggleGreetingViewPosition(up: false)
        }

        updateTableLayoutAlongsideKeyboard(notification) {
            self.rootView.updateInputBarBottomConstraint(toSize: 0)
            self.rootView.setBottomTransitionGlowVisible(false)
        }
    }

    @objc func dismissInputBarView()
    {
        if rootView.stickerCollectionView != nil
        {
            rootView.showStickerIcon()
            dismissStickerView()
        } else {
            resignKeyboard()
        }
    }

    func resignKeyboard()
    {
        if self.rootView.messageTextView.isFirstResponder {
            self.rootView.messageTextView.resignFirstResponder()
        }
    }

    func dismissStickerView()
    {
        let panel = rootView.stickerCollectionView

        panel?.setRenderingPaused(true)

        if rootView.greetingView != nil
        {
            rootView.toggleGreetingViewPosition(up: false)
        }
        self.updateTableLayoutAlongsideStickerPanel(obscuringHeight: 0)
        {
            self.rootView.updateInputBarBottomConstraint(toSize: 0)
            self.rootView.stickerCollectionViewTopConstraint?.constant = 0.0
            self.rootView.setBottomTransitionGlowVisible(false)
        } completion: { finished in
            guard finished else {
                panel?.setRenderingPaused(false)
                self.rootView.reconcileTrailingItemIcon()
                return
            }
            guard self.rootView.stickerCollectionView === panel else { return }
            self.rootView.removeStickerView()
        }
    }

    func dismissStickerPanelAlongsideKeyboard(_ notification: NSNotification)
    {
        guard let stickerView = rootView.stickerCollectionView else { return }

        stickerView.setRenderingPaused(true)

        let distance = rootView.bounds.height - stickerView.frame.minY
        let (duration, options) = keyboardAnimationParameters(from: notification)

        UIView.animate(withDuration: duration, delay: 0, options: options) {
            stickerView.transform = CGAffineTransform(translationX: 0, y: distance)
            self.rootView.setBottomTransitionGlowVisible(true)
        } completion: { finished in
            guard self.rootView.stickerCollectionView === stickerView else { return }

            guard finished else {
                if !self.rootView.messageTextView.isFirstResponder {
                    stickerView.setRenderingPaused(false)
                }
                return
            }

            guard self.rootView.messageTextView.isFirstResponder else {
                self.isKeyboardHidden = true
                stickerView.setRenderingPaused(false)
                self.rootView.reconcileTrailingItemIcon()
                UIView.animate(withDuration: duration, delay: 0, options: options) {
                    stickerView.transform = .identity
                }
                return
            }

            self.rootView.removeStickerView()
        }
    }

    func applyPendingStickerToKeyboardRelayoutIfNeeded()
    {
        guard let notification = pendingStickerToKeyboardRelayout else { return }
        pendingStickerToKeyboardRelayout = nil

        let tableView = rootView.tableView
        guard rootView.stickerCollectionView == nil,
              !isKeyboardHidden,
              !tableView.isTracking,
              !tableView.isDragging,
              !tableView.isDecelerating
        else { return }

        updateTableLayoutAlongsideKeyboard(notification) {
            self.rootView.updateInputBarBottomConstraint(toSize: -self.keyboardRiseHeight)
            self.rootView.setBottomTransitionGlowVisible(true)
        }
    }

    func animateInputBarHeaderViewDestruction()
    {
        guard let inputBarHeaderView = rootView.inputBarHeader else {return}

        UIView.animate(withDuration: 0.3) {
            self.startInputBarHeaderViewDestruction(inputBarHeaderView)
        } completion: { complition in
            if complition {
                self.endInputBarHeaderViewDestruction()
            }
        }
    }

    func startInputBarHeaderViewDestruction(_ inputBarHeaderView: InputBarHeaderView)
    {
        inputBarHeaderView.inputBarHeightConstraint?.constant = 0
        inputBarHeaderView.subviews.forEach({ view in
            view.layer.opacity = 0.0
        })
        self.rootView.sendEditMessageButton.layer.opacity = 0.0
        
        mainQueue {
            self.inputMessageTextViewDelegate.textViewDidChange(self.rootView.messageTextView)
        }
        
        self.rootView.scrollToBottomBtnBottomConstraint.constant += 45
        self.rootView.layoutIfNeeded()
        self.updateTableLayoutAlongsideInputBarHeader(animated: false)
    }

    func endInputBarHeaderViewDestruction() {
        self.rootView.destroyInputBarHeaderView()
        self.rootView.sendEditMessageButton.isHidden = true
        self.rootView.sendEditMessageButton.layer.opacity = 1.0
        self.rootView.inputBarContainer.pinBlurTopConstraint(to: self.rootView.inputBarContainer)
    }

    var keyboardRiseHeight: CGFloat
    {
        guard !isKeyboardHidden else { return 0 }
        return max(0, KeyboardService.shared.keyboardHeight - rootView.safeAreaInsets.bottom)
    }

    var stickerPanelHeight: CGFloat
    {
        let keyboardHeight = KeyboardService.shared.keyboardHeight
        let effectiveHeight = keyboardHeight > 0
            ? keyboardHeight
            : rootView.bounds.height * 0.38
        return max(0, effectiveHeight - rootView.safeAreaInsets.bottom)
    }

    var greetingLineLift: CGFloat
    {
        let extraLines = max(0, inputMessageTextViewDelegate.messageTextViewNumberOfLines - 1)
        let lineHeight = rootView.messageTextView.font?.lineHeight ?? 0
        guard extraLines > 0 else { return 0 }
        let shiftFactor = 2.0 - pow(2.0, CGFloat(1 - extraLines))
        return -(shiftFactor * lineHeight)
    }

    var bottomObscuringHeight: CGFloat
    {
        if rootView.stickerCollectionView != nil { return stickerPanelHeight }
        return keyboardRiseHeight
    }

    func tableViewBottomInset(obscuringHeightOverride: CGFloat? = nil) -> CGFloat
    {
        let inputBarHeight = rootView.inputBarContainer.bounds.height
        let editViewHeight = rootView.inputBarHeader?.bounds.height ?? 0
        let obscuringHeight = obscuringHeightOverride ?? bottomObscuringHeight
        
        return inputBarHeight + obscuringHeight + editViewHeight + 4 - 20
    }

    func updateTableViewBottomInset(animated: Bool, obscuringHeightOverride: CGFloat? = nil)
    {
        let inset = tableViewBottomInset(obscuringHeightOverride: obscuringHeightOverride)
        let applyInset = {
            self.rootView.tableView.contentInset.bottom = inset
            self.rootView.tableView.verticalScrollIndicatorInsets.bottom = inset
        }
        
        guard animated else {
            applyInset()
            self.scrollCoordinator.updateTopContentInsetToAnchorContentAtBottom()
            return
        }
        
        UIView.animate(withDuration: 0.27, delay: 0, options: [.curveEaseInOut]) {
            applyInset()
        }
        
        self.scrollCoordinator.updateTopContentInsetToAnchorContentAtBottom()
    }

    func updateTableLayoutAlongsideInputBarHeader(animated: Bool)
    {
        let tableView = rootView.tableView
        let previousBottomInset = tableView.contentInset.bottom
        // See FootNote.swift - [48]
        let previousOffsetY = tableView.contentOffset.y
        
        let applyChanges = {
            self.updateTableViewBottomInset(animated: false)
            
            let insetDelta = tableView.contentInset.bottom - previousBottomInset
            let minOffsetY = -tableView.adjustedContentInset.top
            let maxOffsetY = max(minOffsetY,
                                 tableView.contentSize.height - tableView.bounds.height + tableView.adjustedContentInset.bottom)
            tableView.contentOffset.y = min(max(previousOffsetY + insetDelta, minOffsetY), maxOffsetY)
        }
        
        guard animated else {
            applyChanges()
            scrollCoordinator.reconcileSectionHeaderVisibilityAfterOffsetShift(animated: false)
            return
        }
        
        UIView.animate(withDuration: 0.27, delay: 0, options: [.curveEaseInOut]) {
            applyChanges()
        } completion: { _ in
            self.scrollCoordinator.reconcileSectionHeaderVisibilityAfterOffsetShift(animated: false)
        }
    }

    func updateTableLayoutAlongsideKeyboard(_ notification: NSNotification,
                                                    changes: @escaping () -> Void)
    {
        let tableView = rootView.tableView
        let previousBottomInset = tableView.contentInset.bottom
        // See FootNote.swift - [48]
        let previousOffsetY = tableView.contentOffset.y
        let (duration, options) = keyboardAnimationParameters(from: notification)
        
        UIView.animate(withDuration: duration, delay: 0, options: options) {
            changes()
            
            self.updateTableViewBottomInset(animated: false)
            
            let insetDelta = tableView.contentInset.bottom - previousBottomInset
            let minOffsetY = -tableView.adjustedContentInset.top
            let maxOffsetY = max(minOffsetY,
                                 tableView.contentSize.height - tableView.bounds.height + tableView.adjustedContentInset.bottom)
            tableView.contentOffset.y = min(max(previousOffsetY + insetDelta, minOffsetY), maxOffsetY)

            // See FootNote.swift - [49]
        } completion: { _ in
            self.scrollCoordinator.reconcileSectionHeaderVisibilityAfterOffsetShift(animated: true)
        }
    }

    func updateTableLayoutAlongsideStickerPanel
    (
        obscuringHeight: CGFloat,
        changes: @escaping () -> Void,
        completion: ((Bool) -> Void)? = nil
    )
    {
        let tableView = rootView.tableView
        let previousBottomInset = tableView.contentInset.bottom
        // See FootNote.swift - [48]
        let previousOffsetY = tableView.contentOffset.y

        UIView.animate(withDuration: 0.27, delay: 0, options: [.curveEaseInOut])
        {
            changes()

            self.updateTableViewBottomInset(animated: false,
                                            obscuringHeightOverride: obscuringHeight)
            
            let insetDelta = tableView.contentInset.bottom - previousBottomInset
            let minOffsetY = -tableView.adjustedContentInset.top
            let maxOffsetY = max(minOffsetY,
                                 tableView.contentSize.height - tableView.bounds.height + tableView.adjustedContentInset.bottom)
            tableView.contentOffset.y = min(max(previousOffsetY + insetDelta, minOffsetY), maxOffsetY)

            // See FootNote.swift - [49]
        } completion: { finished in
            self.scrollCoordinator.reconcileSectionHeaderVisibilityAfterOffsetShift(animated: false)
            completion?(finished)
        }
    }

    func keyboardAnimationParameters(from notification: NSNotification)
        -> (duration: TimeInterval, options: UIView.AnimationOptions)
    {
        let info = notification.userInfo
        let reportedDuration = (info?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue
        let rawCurve = (info?[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.uintValue
            ?? UInt(UIView.AnimationCurve.easeInOut.rawValue)
        
        let duration = reportedDuration.flatMap { $0 > 0 ? $0 : nil } ?? 0.25
        let options = UIView.AnimationOptions(rawValue: rawCurve << 16).union(.beginFromCurrentState)
        
        return (duration, options)
    }

    func adjustTableViewContent(withUpdatedNumberOfLines numberOfLines: Int,
                                        currentNumberOfLines: Int)
    {
        let textView = rootView.messageTextView
        let tableView = rootView.tableView
        let numberOfAddedLines = CGFloat(numberOfLines - currentNumberOfLines)
        
        // See FootNote.swift - [50]
        guard numberOfLines != inputMessageTextViewDelegate.messageTextViewNumberOfLines else { return }
        
        inputMessageTextViewDelegate.updateLinesNumber(numberOfLines)
        
        if rootView.greetingView != nil
        {
            rootView.updateGreetingLineLift(self.greetingLineLift)
        }
        
        guard numberOfAddedLines != 0 else { return }
        
        let updatedContentOffset = CGPoint(x: tableView.contentOffset.x,
                                           y: tableView.contentOffset.y + (textView.font!.lineHeight * numberOfAddedLines))
        
        UIView.animate(withDuration: 0.15) {
            self.updateTableViewBottomInset(animated: false)
            tableView.setContentOffset(updatedContentOffset, animated: false)
        } completion: { _ in
            self.scrollCoordinator.reconcileSectionHeaderVisibilityAfterOffsetShift(animated: false)
        }
    }

    @objc func closeInputBarHeaderView()
    {
        if rootView.inputBarHeader != nil
        {
            if case .image(_) = self.rootView.inputBarHeader?.mode, inputMessageTextViewDelegate.isTextViewEmpty
            {
                rootView.toggleVoiceRecButtonVisibility(true)
            }
            viewModel.resetCurrentReplyMessageIfNeeded()
            animateInputBarHeaderViewDestruction()
        }
    }
}

//
//  MessageMenuPresenter.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 10/22/26.
//

import UIKit
import SwiftUI

// See FootNote.swift - [120]
final class MessageMenuPresenter: NSObject
{
    private enum Metrics
    {
        static let panelSpacing: CGFloat = 14.0
        static let menuGap: CGFloat = 12.0
        static let screenEdgeInset: CGFloat = 8.0
        static let flightDuration: TimeInterval = 0.16
    }

    private let rootView: ChatRoomRootView
    private let message: Message
    private let bubbleSourceView: UIView
    private let optionGroups: [[MessageMenuOption]]
    private let onReactionSelection: (String) -> Void
    private let onFinished: () -> Void
    // See FootNote.swift - [121]
    private var preCapturedImage: UIImage?

    private var overlayView: UIView?
    private var dimmingView: UIView?
    private var blurView: UIVisualEffectView?
    private var bubblePreviewView: UIImageView?
    private var menuCardView: MessageMenuCardView?
    private var reactionPanelHostView: UIView?

    private var isPresented = false
    private var isDismissalRunning = false

    private var flightTrackingLink: CADisplayLink?
    private var flightStartCenter: CGPoint = .zero
    private var flightBaselineSourceCenter: CGPoint = .zero
    private var flightStartTime: CFTimeInterval = 0

    private var keyboardHideObserver: NSObjectProtocol?
    private var didStartEntrance = false
    private var didResignKeyboard = false

    // See FootNote.swift - [122]

    private var bubbleOriginFrame: CGRect = .zero
    private var bubbleLandedFrame: CGRect = .zero
    private var panelLandedFrame: CGRect = .zero
    private var menuLandedFrame: CGRect = .zero

    deinit
    {
        flightTrackingLink?.invalidate()
        if let observer = keyboardHideObserver
        {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    init(rootView: ChatRoomRootView,
         message: Message,
         bubbleSourceView: UIView,
         optionGroups: [[MessageMenuOption]],
         preCapturedImage: UIImage? = nil,
         onReactionSelection: @escaping (String) -> Void,
         onFinished: @escaping () -> Void)
    {
        self.rootView = rootView
        self.message = message
        self.bubbleSourceView = bubbleSourceView
        self.optionGroups = optionGroups
        self.preCapturedImage = preCapturedImage
        self.onReactionSelection = onReactionSelection
        self.onFinished = onFinished
        super.init()
        KeyboardWindowLocator.installFrameTracking()
    }

    // MARK: - Presentation

    func present()
    {
        guard !isPresented else { return }

        let pressedTransform = bubbleSourceView.transform
        if preCapturedImage == nil
        {
            // See FootNote.swift - [123]
            bubbleSourceView.transform = .identity
            guard let captured = MessageMenuPresenter.captureBubbleImage(
                from: bubbleSourceView,
                afterScreenUpdates: true)
            else
            {
                bubbleSourceView.transform = pressedTransform
                onFinished()
                return
            }
            bubbleSourceView.transform = pressedTransform
            preCapturedImage = captured
        }
        isPresented = true

        // See FootNote.swift - [124]
        bubbleSourceView.alpha = 0

        // See FootNote.swift - [125]
        let sourceSuperview = bubbleSourceView.superview ?? rootView
        let centerInRoot = rootView.convert(bubbleSourceView.center, from: sourceSuperview)
        let trueSize = bubbleSourceView.bounds.size
        bubbleOriginFrame = CGRect(x: centerInRoot.x - trueSize.width / 2,
                                   y: centerInRoot.y - trueSize.height / 2,
                                   width: trueSize.width,
                                   height: trueSize.height)
        computeLandedFrames()
        guard let bubbleImage = preCapturedImage
        else
        {
            onFinished()
            return
        }

        let appWindow = rootView.window
        let keyboardIsUp = KeyboardWindowLocator.isKeyboardFrameUp(relativeTo: appWindow)
        let keyboardWindow = keyboardIsUp
            ? appWindow.flatMap { KeyboardWindowLocator.window(in: $0.windowScene!) }
            : nil

        if let keyboardWindow
        {
            buildOverlayView(with: bubbleImage,
                             initialTransform: pressedTransform,
                             keyboardHost: keyboardWindow)
            startEntranceAnimations(with: nil)
        }
        else
        {
            buildOverlayView(with: bubbleImage,
                             initialTransform: pressedTransform,
                             keyboardHost: nil)
            if findFirstResponder(in: rootView) != nil
            {
                orchestrateKeyboardHideAndEntrance()
            }
            else
            {
                startEntranceAnimations(with: nil)
            }
        }
    }

    func dismiss(completion: (() -> Void)? = nil)
    {
        guard isPresented, !isDismissalRunning else
        {
            return
        }
        isPresented = false
        isDismissalRunning = true

        // See FootNote.swift - [126]
        if let copy = bubblePreviewView
        {
            copy.layer.removeAllAnimations()
            copy.transform = .identity
        }

        UIView.animate(withDuration: 0.15,
                       delay: 0,
                       options: [.curveEaseIn, .beginFromCurrentState])
        {
            self.menuCardView?.transform = CGAffineTransform(scaleX: 0.4, y: 0.4)
            self.menuCardView?.alpha = 0
            self.reactionPanelHostView?.alpha = 0
        }

        // See FootNote.swift - [127]
        flightStartCenter = bubblePreviewView?.center ?? .zero
        flightBaselineSourceCenter = liveSourceCenter()
            ?? CGPoint(x: bubbleOriginFrame.midX, y: bubbleOriginFrame.midY)
        flightStartTime = CACurrentMediaTime()
        let trackingLink = CADisplayLink(target: self,
                                         selector: #selector(trackBubbleFlight))
        trackingLink.add(to: .main, forMode: .common)
        flightTrackingLink = trackingLink
        UIView.animate(withDuration: 0.3,
                       delay: 0,
                       options: [.curveEaseInOut, .beginFromCurrentState],
                       animations: {
            self.blurView?.effect = nil
            self.dimmingView?.alpha = 0
        }, completion: { _ in
            self.flightTrackingLink?.invalidate()
            self.flightTrackingLink = nil
            guard let overlay = self.overlayView else { return }
            self.bubbleSourceView.transform = .identity
            self.bubbleSourceView.alpha = 1
            overlay.removeFromSuperview()
            self.disposeOverlay()
            self.restoreKeyboardIfNeeded()
            self.onFinished()
            completion?()
        })
    }

    // MARK: - Flight tracking

    @objc private func trackBubbleFlight()
    {
        guard let preview = bubblePreviewView else
        {
            flightTrackingLink?.invalidate()
            flightTrackingLink = nil
            return
        }
        let progress = min(1, (CACurrentMediaTime() - flightStartTime) / Metrics.flightDuration)
        let eased = flightEase(CGFloat(progress))
        let originCenter = CGPoint(x: bubbleOriginFrame.midX, y: bubbleOriginFrame.midY)
        var x = flightStartCenter.x + (originCenter.x - flightStartCenter.x) * eased
        var y = flightStartCenter.y + (originCenter.y - flightStartCenter.y) * eased
        if let liveCenter = liveSourceCenter()
        {
            x += (liveCenter.x - flightBaselineSourceCenter.x) * eased
            y += (liveCenter.y - flightBaselineSourceCenter.y) * eased
        }
        preview.center = CGPoint(x: x, y: y)
    }

    // See FootNote.swift - [128]
    private func liveSourceCenter() -> CGPoint?
    {
        guard let preview = bubblePreviewView,
              let container = preview.superview,
              let sourceWindow = bubbleSourceView.window
        else { return nil }

        let sourceLayer = bubbleSourceView.layer.presentation() ?? bubbleSourceView.layer
        let windowLayer = sourceWindow.layer.presentation() ?? sourceWindow.layer
        let frameInWindow = sourceLayer.convert(sourceLayer.bounds, to: windowLayer)
        let centerInWindow = CGPoint(x: frameInWindow.midX, y: frameInWindow.midY)
        guard let containerWindow = container.window else { return nil }
        let centerInContainerWindow = sourceWindow.convert(centerInWindow, to: containerWindow)
        return container.convert(centerInContainerWindow, from: containerWindow)
    }

    private func flightEase(_ t: CGFloat) -> CGFloat
    {
        t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
    }

    // MARK: - Layout resolution

    private func computeLandedFrames()
    {
        let navBottom = rootView.safeAreaInsets.top
        let screenCenterY = rootView.bounds.midY
        let currentCenterY = bubbleOriginFrame.midY

        let inputBarTop = max(rootView.inputBarContainer.frame.minY,
                              rootView.bounds.midY * 0.3)
        let bandTop = navBottom + Metrics.screenEdgeInset
        let bandBottom = inputBarTop - Metrics.screenEdgeInset

        let panelSize = CGSize(width: 306, height: ReactionPanelView.panelHeight)
        let menuSize = MessageMenuCardView.preferredSize(for: optionGroups)

        let minBubbleCenterY = bandTop + panelSize.height + Metrics.panelSpacing
            + bubbleOriginFrame.height / 2
        let maxBubbleCenterY = bandBottom - menuSize.height
            - Metrics.menuGap - bubbleOriginFrame.height / 2
        let bandMiddleY = bandTop + (bandBottom - bandTop) / 2

        var landedCenterY = currentCenterY

        if currentCenterY > screenCenterY
        {
            if minBubbleCenterY <= maxBubbleCenterY
            {
                landedCenterY = min(max(bandMiddleY, minBubbleCenterY), maxBubbleCenterY)
            }
            else
            {
                // See FootNote.swift - [129]
                landedCenterY = bandMiddleY
            }
        }
        else
        {
            landedCenterY = max(currentCenterY, minBubbleCenterY)
        }

        bubbleLandedFrame = CGRect(
            x: bubbleOriginFrame.minX,
            y: landedCenterY - bubbleOriginFrame.height / 2,
            width: bubbleOriginFrame.width,
            height: bubbleOriginFrame.height)

        let panelX = max(Metrics.screenEdgeInset,
                         min(bubbleLandedFrame.maxX - panelSize.width,
                             rootView.bounds.width - panelSize.width - Metrics.screenEdgeInset))

        panelLandedFrame = CGRect(
            x: panelX,
            y: bubbleLandedFrame.minY - Metrics.panelSpacing - panelSize.height,
            width: panelSize.width,
            height: panelSize.height)

        let menuX = max(Metrics.screenEdgeInset,
                        min(bubbleLandedFrame.maxX - menuSize.width,
                            rootView.bounds.width - menuSize.width - Metrics.screenEdgeInset))
        menuLandedFrame = CGRect(
            x: menuX,
            y: bubbleLandedFrame.maxY + Metrics.menuGap,
            width: menuSize.width,
            height: menuSize.height)
    }

    // MARK: - Overlay construction

    private func buildOverlayView(with bubbleImage: UIImage,
                                  initialTransform: CGAffineTransform,
                                  keyboardHost: UIWindow?)
    {
        // See FootNote.swift - [130]
        let appWindow = rootView.window
        let host = keyboardHost ?? appWindow ?? rootView
        let overlay = UIView(frame: host.bounds)
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        if host !== appWindow
        {
            // See FootNote.swift - [131]
            overlay.layer.zPosition = 1_000
            overlay.overrideUserInterfaceStyle = (appWindow ?? rootView).traitCollection.userInterfaceStyle
        }

        let dimming = UIView(frame: overlay.bounds)
        dimming.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dimming.backgroundColor = .black
        dimming.alpha = 0
        overlay.addSubview(dimming)

        let blur = UIVisualEffectView(effect: nil)
        blur.frame = overlay.bounds
        blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.addSubview(blur)

        let contentContainer = UIView(frame: rootView.convert(rootView.bounds, to: host))
        contentContainer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.addSubview(contentContainer)

        let bubblePreview = UIImageView(image: bubbleImage)
        bubblePreview.frame = bubbleOriginFrame
        bubblePreview.transform = initialTransform
        bubblePreview.contentMode = .scaleToFill
        if message.sticker != nil,
           let sticker = findStickerView(in: bubbleSourceView)
        {
            let stickerFrame = sticker.convert(sticker.bounds, to: bubbleSourceView)
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = bubbleImage.scale
            format.opaque = false
            bubblePreview.image = UIGraphicsImageRenderer(size: bubbleImage.size, format: format).image { context in
                bubbleImage.draw(at: .zero)
                context.cgContext.clear(stickerFrame)
            }

            let animatedSticker = sticker.makeAnimatedPreviewView()
            animatedSticker.frame = stickerFrame
            bubblePreview.addSubview(animatedSticker)
        }
        contentContainer.addSubview(bubblePreview)

        var reactionPanelView = ReactionPanelView()
        reactionPanelView.panelAnchor =
            message.senderId == AuthenticationManager.shared.authenticatedUser?.uid
            ? .trailing
            : .leading
        reactionPanelView.onReactionSelection = { [weak self] reactionEmoji in
            guard let self else { return }
            self.onReactionSelection(reactionEmoji)
            self.dismiss()
        }
        let reactionPanelHost = UIHostingController(rootView: reactionPanelView).view!
        reactionPanelHost.backgroundColor = .clear
        reactionPanelHost.frame = panelLandedFrame
        contentContainer.addSubview(reactionPanelHost)

        let menuCard = MessageMenuCardView(frame: menuLandedFrame, optionGroups: optionGroups)
        anchorLayerToTopCenter(menuCard)
        menuCard.transform = CGAffineTransform(scaleX: 0.4, y: 0.4)
        menuCard.alpha = 0
        menuCard.onSelectionHandled = { [weak self] in
            self?.dismiss()
        }
        contentContainer.addSubview(menuCard)

        let tapGesture = UITapGestureRecognizer(target: self,
                                                action: #selector(handleOverlayTap))
        tapGesture.delegate = self
        overlay.addGestureRecognizer(tapGesture)

        overlayView = overlay
        dimmingView = dimming
        blurView = blur
        bubblePreviewView = bubblePreview
        reactionPanelHostView = reactionPanelHost
        menuCardView = menuCard

        host.addSubview(overlay)
    }

    private func disposeOverlay()
    {
        overlayView = nil
        dimmingView = nil
        blurView = nil
        bubblePreviewView = nil
        reactionPanelHostView = nil
        menuCardView = nil
    }

    // MARK: - Animations

    // MARK: - Keyboard-aware choreography

    // See FootNote.swift - [132]
    private func orchestrateKeyboardHideAndEntrance()
    {
        didResignKeyboard = true
        keyboardHideObserver = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillHideNotification,
            object: nil,
            queue: .main) { [weak self] note in
                self?.startEntranceAnimations(with: note)
            }
        _ = rootView.endEditing(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            self?.startEntranceAnimations(with: nil)
        }
    }

    private func findStickerView(in view: UIView) -> StickerView?
    {
        if let sticker = view as? StickerView { return sticker }
        for subview in view.subviews {
            if let sticker = findStickerView(in: subview) { return sticker }
        }
        return nil
    }

    private func startEntranceAnimations(with hideNote: Notification?)
    {
        if let observer = keyboardHideObserver
        {
            NotificationCenter.default.removeObserver(observer)
            keyboardHideObserver = nil
        }
        guard isPresented, !didStartEntrance else { return }
        didStartEntrance = true

        let keyboardDriven = hideNote != nil && hideNote?.userInfo != nil
        let keyboardDuration = hideNote?.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        let keyboardCurveRaw = hideNote?.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt
            ?? UInt(UIView.AnimationCurve.easeInOut.rawValue)

        UIView.animate(withDuration: max(keyboardDuration, Metrics.flightDuration),
                       delay: 0,
                       options: [.beginFromCurrentState,
                                 UIView.AnimationOptions(rawValue: keyboardCurveRaw << 16)])
        {
            self.blurView?.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
            self.dimmingView?.alpha = 0.25
        }

        let contentDelay = keyboardDriven
            ? min(0.12, max(0.04, keyboardDuration * 0.35))
            : 0.0

        UIView.animate(withDuration: Metrics.flightDuration,
                       delay: contentDelay,
                       options: [.curveEaseInOut, .beginFromCurrentState])
        {
            // See FootNote.swift - [133]
            self.bubblePreviewView?.center = CGPoint(x: self.bubbleLandedFrame.midX,
                                                     y: self.bubbleLandedFrame.midY)
        }

        // See FootNote.swift - [134]
        UIView.animate(withDuration: 0.25,
                       delay: contentDelay,
                       usingSpringWithDamping: 1.0,
                       initialSpringVelocity: 0.1,
                       options: [.beginFromCurrentState])
        {
            self.bubblePreviewView?.transform = .identity
        }

        UIView.animate(withDuration: 0.3,
                       delay: contentDelay,
                       usingSpringWithDamping: 1.0,
                       initialSpringVelocity: 0.1,
                       options: [.beginFromCurrentState])
        {
            self.bubbleSourceView.transform = .identity
        }

        UIView.animate(withDuration: 0.4,
                       delay: 0.08 + contentDelay,
                       usingSpringWithDamping: 0.75,
                       initialSpringVelocity: 0.6,
                       options: [.beginFromCurrentState])
        {
            self.menuCardView?.transform = .identity
            self.menuCardView?.alpha = 1
        }
    }

    // See FootNote.swift - [135]
    private func restoreKeyboardIfNeeded()
    {
        guard didResignKeyboard else { return }
        didResignKeyboard = false
        rootView.messageTextView.becomeFirstResponder()
    }

    private func findFirstResponder(in view: UIView) -> UIResponder?
    {
        if view.isFirstResponder { return view }
        for subview in view.subviews
        {
            if let found = findFirstResponder(in: subview) { return found }
        }
        return nil
    }

    private func anchorLayerToTopCenter(_ view: UIView)
    {
        let oldAnchor = view.layer.anchorPoint
        let oldPosition = view.layer.position
        view.layer.anchorPoint = CGPoint(x: 0.5, y: 0)
        view.layer.position = CGPoint(
            x: oldPosition.x + (0.5 - oldAnchor.x) * view.bounds.width,
            y: oldPosition.y + (0 - oldAnchor.y) * view.bounds.height)
    }

    // MARK: - Interaction

    @objc private func handleOverlayTap()
    {
        dismiss()
    }

    // MARK: - Snapshot

    // See FootNote.swift - [136]
    static func captureBubbleImage(from sourceView: UIView,
                                   afterScreenUpdates: Bool) -> UIImage?
    {
        guard sourceView.bounds.width > 0, sourceView.bounds.height > 0 else { return nil }

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = UIScreen.main.scale
        format.opaque = false

        return UIGraphicsImageRenderer(bounds: sourceView.bounds, format: format).image
        { _ in
            sourceView.drawHierarchy(in: sourceView.bounds,
                                     afterScreenUpdates: afterScreenUpdates)
        }
    }
}

// MARK: - Backdrop tap delegate

extension MessageMenuPresenter: UIGestureRecognizerDelegate
{
    // See FootNote.swift - [137]
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldReceive touch: UITouch
    ) -> Bool
    {
        guard let menuCard = menuCardView, let overlay = overlayView else { return true }
        return !menuCard.frame.contains(touch.location(in: overlay))
    }
}

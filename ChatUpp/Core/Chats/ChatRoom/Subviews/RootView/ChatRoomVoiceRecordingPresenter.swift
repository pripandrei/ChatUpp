//
//  ChatRoomVoiceRecordingPresenter.swift
//  ChatUpp
//

import UIKit
import Combine

/// Presents the voice-recording UI inside the input bar (counter label, cancel button, button animations).
final class ChatRoomVoiceRecordingPresenter: NSObject
{
    private unowned let rootView: ChatRoomRootView

    private var sendMessageButtonPropertyAnimator: UIViewPropertyAnimator?
    private var cancelButtonCenterXConstraint: NSLayoutConstraint?
    private var recordingTimer: Timer?
    private var recCounterLabel: UILabel?
    private var recRedDotView: UIView?
    private var recLabelsStackView: UIStackView?
    private(set) var cancelRecButton: UIButton?

    init(rootView: ChatRoomRootView)
    {
        self.rootView = rootView
    }

    func setupVoiceRecUIComponents()
    {
        toggleMessageTextviewInteraction(isDisabled: true)
        createRecLabelsStackView()
        resizeSendMessageButtonWithAnimation(aniamationState: .creation)
        animateRecLabelsStackViewAppearance(animationState: .creation)
        animateRedDotBlink()
        setupCancelRecButton()
        animateCancelButtonAppearnace(animationState: .creation)
        animateTextViewResize(animationState: .creation)
        animateStickerIconVisibility(animationState: .destruction)
    }

    func destroyVoiceRecUIComponents()
    {
        resizeSendMessageButtonWithAnimation(aniamationState: .destruction)
        animateCancelButtonAppearnace(animationState: .destruction)
        animateRecLabelsStackViewAppearance(animationState: .destruction)
        animateTextViewResize(animationState: .destruction)
        animateStickerIconVisibility(animationState: .creation)
        
        executeAfter(seconds: 0.4) { [weak self] in
            self?.recLabelsStackView?.arrangedSubviews.forEach { view in
                self?.recLabelsStackView?.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
            self?.recLabelsStackView?.removeFromSuperview()
            self?.cancelRecButton?.removeFromSuperview()
            
            self?.recLabelsStackView = nil
            self?.recCounterLabel = nil
            self?.recRedDotView = nil
            self?.cancelRecButton = nil
        }
        toggleMessageTextviewInteraction(isDisabled: false)
        cancelButtonCenterXConstraint = nil
    }

    func toggleMessageTextviewInteraction(isDisabled: Bool)
    {
        rootView.messageTextView.isInputDisabled = isDisabled
    }

    private func animateCancelButtonAppearnace(animationState: AnimationState)
    {
        rootView.layoutIfNeeded()
        UIView.animate(withDuration: 0.2, delay: 0.0, animations: {
            self.cancelRecButton?.alpha = animationState == .creation ? 1.0 : 0.0
            self.cancelButtonCenterXConstraint?.constant = 20
        })
    }

    private func animateStickerIconVisibility(animationState: AnimationState)
    {
        UIView.animate(withDuration: 0.15) {
            self.rootView.trailingItemView.alpha = animationState == .creation ? 1.0 : 0.0
        }
    }

    private func animateRecLabelsStackViewAppearance(animationState: AnimationState)
    {
        rootView.layoutIfNeeded()
        UIView.animate(withDuration: 0.25) {
            self.recLabelsStackView?.alpha = animationState == .creation ? 1.0 : 0.0
        }
    }

    private func resizeSendMessageButtonWithAnimation(aniamationState: AnimationState)
    {
        if aniamationState == .creation
        {
            UIView.animate(withDuration: 0.15)
            {
                self.rootView.voiceRecButton.transform = CGAffineTransform(scaleX: 0.01, y: 0.01)
                self.rootView.sendMessageButton.isHidden = false
                self.rootView.sendMessageButton.transform = CGAffineTransform(scaleX: 1.3, y: 1.3)
            } completion: { _ in
                UIView.animate(withDuration: 0.1, delay: 0.0, options: [.curveEaseIn]) {
                    self.rootView.sendMessageButton.transform = CGAffineTransform(scaleX: 1.0, y: 1.0)
                } completion: { _ in
                    UIView.animate(withDuration: 0.1, delay: 0.0, options: [.curveEaseOut]) {
                        self.rootView.sendMessageButton.transform = CGAffineTransform(scaleX: 1.1, y: 1.1)
                    }
                }
                self.rootView.voiceRecButton.isHidden = true
            }
            
            return
        }
        
        rootView.voiceRecButton.isHidden = false
        
        UIView.animate(withDuration: 0.15)
        {
            self.rootView.sendMessageButton.transform = CGAffineTransform(scaleX: 0.01, y: 0.01)
            self.rootView.voiceRecButton.transform = .identity
        } completion: { _ in
            self.rootView.sendMessageButton.isHidden = true
        }
    }

    private func animateRedDotBlink()
    {
        recRedDotView?.alpha = 1.0
        
        UIView.animate(withDuration: 0.5, delay: 0.3, options: [.repeat, .autoreverse])
        {
            self.recRedDotView?.alpha = 0.0
        }
    }

    private func animateTextViewResize(animationState: AnimationState)
    {
        UIView.animate(withDuration: 0.3, delay: 0.0, options: [.curveEaseOut])
        {
            self.rootView.inputBarStackLeadingConstraint.constant = animationState == .creation ? -30 : 20
            self.rootView.addPictureButton.transform = animationState == .creation ? .init(translationX: -40, y: 0.0) : .identity
            self.rootView.layoutIfNeeded()
        }
    }

    private func createRecLabelsStackView()
    {
        self.recLabelsStackView = UIStackView()
        recLabelsStackView?.axis = .horizontal
        recLabelsStackView?.spacing = 5
        recLabelsStackView?.translatesAutoresizingMaskIntoConstraints = false
        
        self.recRedDotView = makeRecRedDotView()
        self.recCounterLabel = makeRecCounterLabel()
        
        recLabelsStackView?.addArrangedSubview(self.recRedDotView!)
        recLabelsStackView?.addArrangedSubview(self.recCounterLabel!)
        recLabelsStackView?.alpha = 0.0
        
        rootView.inputBarContainer.addSubview(recLabelsStackView!)
        
        NSLayoutConstraint.activate([
            recLabelsStackView!.leadingAnchor.constraint(equalTo: rootView.messageTextView.leadingAnchor, constant: 15),
            recLabelsStackView!.centerYAnchor.constraint(equalTo: rootView.messageTextView.centerYAnchor),
        ])
    }

    func makeRecRedDotView() -> UIView
    {
        let dot = UIView()
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.backgroundColor = .red
        dot.layer.cornerRadius = 5

        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 10),
            dot.heightAnchor.constraint(equalToConstant: 10)
        ])

        return dot
    }

    func makeRecCounterLabel() -> UILabel
    {
        let label = UILabel()
        label.numberOfLines = 1
        label.text = "00:00"
        label.font = UIFont.systemFont(ofSize: 14, weight: .medium)
        label.textColor = .white
        
        return label
    }

    private func setupCancelRecButton()
    {
        self.cancelRecButton = UIButton(type: .custom)
        self.cancelRecButton?.setTitle("Cancel", for: .normal)
        self.cancelRecButton?.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        self.cancelRecButton?.setTitleColor(ColorScheme.actionButtonsTintColor, for: .normal)
        self.cancelRecButton?.translatesAutoresizingMaskIntoConstraints = false
        self.cancelRecButton?.addTarget(self, action: #selector(cancelVoiceRecording), for: .touchUpInside)
        self.cancelRecButton?.alpha = 0.0
        
        rootView.inputBarContainer.addSubview(cancelRecButton!)
        
        self.cancelButtonCenterXConstraint = self.cancelRecButton!.centerXAnchor.constraint(
            equalTo: rootView.messageTextView.centerXAnchor,
            constant: 100
        )
        cancelButtonCenterXConstraint?.isActive = true
        
        NSLayoutConstraint.activate([
            self.cancelRecButton!.centerYAnchor.constraint(equalTo: rootView.messageTextView.centerYAnchor),
        ])
    }

    @objc func cancelVoiceRecording()
    {
        rootView.cancelRecordingSubject.send()
    }

    func updateRecCounterLabelText(with time: String)
    {
        recCounterLabel?.text = time
    }

    func toggleVoiceRecButtonVisibility(_ isShown: Bool)
    {
        sendMessageButtonPropertyAnimator?.stopAnimation(true)
        sendMessageButtonPropertyAnimator = nil
        
        let buttonToShow = isShown ? rootView.voiceRecButton : rootView.sendMessageButton
        let buttonToHide = isShown ? rootView.sendMessageButton : rootView.voiceRecButton
        
        buttonToShow.isHidden = false
        buttonToShow.transform = CGAffineTransform(scaleX: 0.01, y: 0.01)
        
        sendMessageButtonPropertyAnimator = UIViewPropertyAnimator.runningPropertyAnimator(
            withDuration: 0.1,
            delay: 0.0,
            animations: {
                buttonToHide.transform = CGAffineTransform(scaleX: 1.2, y: 1.2)
            },
            completion: { [weak self] _ in
                self?.sendMessageButtonPropertyAnimator = UIViewPropertyAnimator.runningPropertyAnimator(
                    withDuration: 0.2,
                    delay: 0.0,
                    animations: {
                        buttonToHide.transform = CGAffineTransform(scaleX: 0.01, y: 0.01)
                        buttonToShow.transform = .identity
                    },
                    completion: { _ in
                        buttonToHide.isHidden = true
                    }
                )
            }
        )
    }
}

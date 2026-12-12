//
//  ChatRoomInputBarHeaderPresenter.swift
//  ChatUpp
//

import UIKit

/// Presents and dismisses the input bar header (edit / reply / image preview).
final class ChatRoomInputBarHeaderPresenter
{
    private unowned let rootView: ChatRoomRootView

    private(set) var inputBarHeader          : InputBarHeaderView?

    init(rootView: ChatRoomRootView)
    {
        self.rootView = rootView
    }

    func setupInputBarHeaderView(mode: InputBarHeaderView.Mode)
    {
        if self.inputBarHeader == nil
        {
            inputBarHeader = InputBarHeaderView(mode: mode) 
            setupInputBarHeaderConstraints()
            inputBarHeader?.transform = CGAffineTransform(translationX: 0, y: 80)
            rootView.layoutIfNeeded()
            
            UIView.animate(withDuration: 0.3)
            {
                self.rootView.inputBarContainer.pinBlurTopConstraint(to: self.inputBarHeader!)
                self.inputBarHeader?.transform = .identity
                self.rootView.scrollToBottomBtnBottomConstraint.constant -= 45
                // See FootNote.swift - [151]
                self.rootView.layoutIfNeeded()
                self.rootView.updateTableViewContentAttributes(isInputBarHeaderRemoved: false)
            }
        } else {
            self.inputBarHeader?.applyMode(mode)
            self.inputBarHeader?.animateComponents(isUpdating: true)
            if !mode.isImage && rootView.messageTextView.text.isEmpty && rootView.voiceRecButton.isHidden
            {
                rootView.toggleVoiceRecButtonVisibility(true)
            }
        }
        
        rootView.sendEditMessageButton.isHidden = !{
            if case .edit = mode { return true }
            return false
        }()
    }

    func destroyInputBarHeaderView() {
        inputBarHeader?.removeSubviews()
        inputBarHeader?.removeFromSuperview()
        inputBarHeader = nil
    }

    private func setupInputBarHeaderConstraints()
    {
        rootView.inputBarContainer.addSubview(inputBarHeader!)
        rootView.inputBarContainer.bringSubviewToFront(inputBarHeader!)
        
        inputBarHeader!.translatesAutoresizingMaskIntoConstraints                                       = false
        inputBarHeader!.leadingAnchor.constraint(equalTo: rootView.leadingAnchor,
                                                 constant: 10).isActive                                 = true
        inputBarHeader!.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -10).isActive = true
        inputBarHeader!.bottomAnchor.constraint(equalTo: rootView.inputBarContainer.topAnchor).isActive          = true
    }
}

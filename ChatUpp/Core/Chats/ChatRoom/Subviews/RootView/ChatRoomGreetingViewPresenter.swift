//
//  ChatRoomGreetingViewPresenter.swift
//  ChatUpp
//

import UIKit

/// Owns the empty-chat greeting view and its keyboard-relative positioning.
final class ChatRoomGreetingViewPresenter
{
    private unowned let rootView: ChatRoomRootView

    private var greetingViewCenterYConstraint: NSLayoutConstraint?

    private(set) var greetingView: GreetingView?

    private var greetingKeyboardLift: CGFloat = 0
    private var greetingLineLift: CGFloat = 0

    init(rootView: ChatRoomRootView)
    {
        self.rootView = rootView
    }

    func setupGreetingView()
    {
        self.greetingView = .init()
        rootView.addSubview(greetingView!)
        
        greetingView?.translatesAutoresizingMaskIntoConstraints = false
        
        let centerYConstraint = greetingView!.centerYAnchor.constraint(equalTo: rootView.centerYAnchor)
        self.greetingViewCenterYConstraint = centerYConstraint
        
        NSLayoutConstraint.activate([
            centerYConstraint,
            greetingView!.centerXAnchor.constraint(equalTo: rootView.centerXAnchor),
            greetingView!.widthAnchor.constraint(equalTo: rootView.widthAnchor, multiplier: 0.6),
            greetingView!.heightAnchor.constraint(equalTo: greetingView!.widthAnchor),
        ])
    }

    func removeGreetingViewIfNeeded()
    {
        guard self.greetingView != nil else {return}
         
        UIView.animate(withDuration: 0.4)
        {
            self.greetingView?.alpha = 0.0
        } completion: { _ in
            self.greetingView?.removeFromSuperview()
            self.greetingView = nil
        }
    }

    func toggleGreetingViewPosition(up: Bool, lineLift: CGFloat = 0)
    {
        let targetKeyboardLift: CGFloat = up ? -130 : 0
        let targetLineLift: CGFloat = up ? lineLift : 0

        // See FootNote.swift - [145]
        guard greetingKeyboardLift != targetKeyboardLift || greetingLineLift != targetLineLift else { return }

        self.greetingKeyboardLift = targetKeyboardLift
        self.greetingLineLift = targetLineLift
        
        UIView.animate(withDuration: 0.3) {
            self.greetingViewCenterYConstraint?.constant = self.greetingKeyboardLift + self.greetingLineLift
            self.rootView.layoutIfNeeded()
        }
    }

    func updateGreetingLineLift(_ lineLift: CGFloat)
    {
        guard greetingKeyboardLift != 0 else {return}
        self.greetingLineLift = lineLift
        
        // See FootNote.swift - [146]
        UIView.animate(withDuration: 0.15) {
            self.greetingViewCenterYConstraint?.constant = self.greetingKeyboardLift + self.greetingLineLift
            self.rootView.layoutIfNeeded()
        }
    }
}

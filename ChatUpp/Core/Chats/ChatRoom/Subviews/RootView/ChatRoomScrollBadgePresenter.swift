//
//  ChatRoomScrollBadgePresenter.swift
//  ChatUpp
//

import UIKit

/// Owns the scroll-to-bottom badge's loading state.
final class ChatRoomScrollBadgePresenter
{
    private unowned let rootView: ChatRoomRootView

    private let scrollBadgeLoadingIndicator = ChatRoomInputBarFactory.makeScrollBadgeLoadingIndicator()

    private var scrollBadgeArrowImage: UIImage?

    init(rootView: ChatRoomRootView)
    {
        self.rootView = rootView
    }

    func setScrollBadgeLoading(_ isLoading: Bool)
    {
        let button = rootView.scrollBadgeButton

        if scrollBadgeLoadingIndicator.superview == nil
        {
            button.addSubview(scrollBadgeLoadingIndicator)
            NSLayoutConstraint.activate([
                scrollBadgeLoadingIndicator.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                scrollBadgeLoadingIndicator.centerYAnchor.constraint(equalTo: button.centerYAnchor)
            ])
        }

        if isLoading
        {
            scrollBadgeLoadingIndicator.startAnimating()
        } else {
            scrollBadgeLoadingIndicator.stopAnimating()
        }

        UIView.transition(with: button,
                          duration: 0.25,
                          options: [.transitionCrossDissolve])
        {
            if isLoading
            {
                self.scrollBadgeArrowImage = button.configuration?.image
                button.configuration?.image = nil
            } else {
                button.configuration?.image = self.scrollBadgeArrowImage
            }
        }
    }
}

//
//  ChatRoomInputBarFactory.swift
//  ChatUpp
//

import UIKit
import NVActivityIndicatorView

/// Builds the chat room's input bar components (text view, buttons, badges).

enum ChatRoomInputBarFactory
{

    static func makeUnseenMessagesBadge() -> UnseenMessagesBadge
    {
        let badge = UnseenMessagesBadge()
        
        badge.backgroundColor = ColorScheme.unseenMessagesBadgeBackgroundColor
        badge.font = UIFont.systemFont(ofSize: 15)
        badge.textColor = .white
        badge.textAlignment = .center
        badge.translatesAutoresizingMaskIntoConstraints = false
        
        return badge
    }

    static func makeMessageTextView() -> MessageTextView
    {
        let messageTextView = MessageTextView()
        
        messageTextView.layer.cornerRadius                        = 15
        messageTextView.font                                      = UIFont(name: "HelveticaNeue", size: 17)

        // See FootNote.swift - [140]
        let verticalInset = (ChatRoomInputBarMetrics.buttonSize - (messageTextView.font?.lineHeight ?? 0)) / 2
        messageTextView.textContainerInset                        = .init(top: verticalInset,
                                                                          left: 7,
                                                                          bottom: verticalInset,
                                                                          right: 50)
        messageTextView.textColor                                 = ColorScheme.textFieldTextColor
        messageTextView.isScrollEnabled                           = true
        messageTextView.textContainer.maximumNumberOfLines        = 0
        messageTextView.translatesAutoresizingMaskIntoConstraints = false
        messageTextView.keyboardAppearance = .dark

        if #available(iOS 26.0, *) {
            messageTextView.backgroundColor = .clear
        } else {
            messageTextView.backgroundColor = ColorScheme.messageTextFieldBackgroundColor
            messageTextView.layer.borderWidth = 0.4
            messageTextView.layer.borderColor = #colorLiteral(red: 0.470990181, green: 0.3475213647, blue: 0.4823801517, alpha: 1).cgColor
        }
        
        return messageTextView
    }

    static func makeSendMessageButton() -> UIButton
    {
        let sendMessageButton = UIButton()
        if #available(iOS 26.0, *) {
            sendMessageButton.configuration                  = .prominentGlass()
            sendMessageButton.configuration?.image           = UIImage(systemName: "arrow.up")
            sendMessageButton.tintColor                      = ColorScheme.sendMessageButtonBackgroundColor.withAlphaComponent(0.65)
            sendMessageButton.configuration?.baseForegroundColor = .white
            sendMessageButton.configuration?.cornerStyle     = .capsule
        } else {
            sendMessageButton.configuration                  = .filled()
            sendMessageButton.configuration?.image           = UIImage(systemName: "arrow.up")
            sendMessageButton.configuration?.baseBackgroundColor = ColorScheme.sendMessageButtonBackgroundColor
        }
        if #available(iOS 26.0, *) {} else {
            sendMessageButton.clipsToBounds = true
        }
        sendMessageButton.isHidden                                  = true
        sendMessageButton.translatesAutoresizingMaskIntoConstraints = false
        return sendMessageButton
    }

    static func makeVoiceRecButton() -> UIButton
    {
        let button = UIButton(type: .custom)

        let originalImage = UIImage(named: "microphone_for_inputbar")
        let imageSize = ChatRoomInputBarMetrics.buttonSize - 12
        let targetSize = CGSize(width: imageSize, height: imageSize)
        let resizedImage = originalImage?.resize(to: targetSize)

        if #available(iOS 26.0, *) {
            var config = UIButton.Configuration.glass()
            config.image                 = resizedImage?.withRenderingMode(.alwaysTemplate)
            config.baseForegroundColor   = .systemGray
            config.cornerStyle           = .capsule
            button.configuration         = config
        } else {
            var config = UIButton.Configuration.bordered()

            config.image                 = resizedImage?.withRenderingMode(.alwaysTemplate)
            config.baseForegroundColor   = .systemGray
            config.baseBackgroundColor   = ColorScheme.messageTextFieldBackgroundColor

            config.background.strokeColor = #colorLiteral(red: 0.470990181, green: 0.3475213647, blue: 0.4823801517, alpha: 1)
            config.background.strokeWidth = 0.5
            config.background.cornerRadius = ChatRoomInputBarMetrics.buttonSize / 2

            button.configuration = config
        }

        button.adjustsImageSizeForAccessibilityContentSizeCategory = false
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    static func makeAddPictureButton() -> UIButton
    {
        let button = UIButton(type: .custom)

        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)

        if #available(iOS 26.0, *) {
            var config = UIButton.Configuration.glass()
            config.image                 = UIImage(systemName: "plus")?.withConfiguration(symbolConfig)
            config.baseForegroundColor   = .systemGray
            config.cornerStyle           = .capsule
            button.configuration         = config
        } else {
            var config = UIButton.Configuration.bordered()

            config.image                      = UIImage(systemName: "plus")?.withConfiguration(symbolConfig)
            button.clipsToBounds              = true

            config.background.strokeColor = #colorLiteral(red: 0.470990181, green: 0.3475213647, blue: 0.4823801517, alpha: 1)
            config.background.strokeWidth = 0.5
            config.background.cornerRadius = ChatRoomInputBarMetrics.buttonSize / 2

            config.baseForegroundColor = .systemGray
            config.baseBackgroundColor = ColorScheme.messageTextFieldBackgroundColor

            button.configuration = config
        }

        button.translatesAutoresizingMaskIntoConstraints = false
        button.adjustsImageSizeForAccessibilityContentSizeCategory = false

        return button
    }

    static func makeSendEditMessageButton() -> UIButton
    {
        let sendEditMessageButton = UIButton()
        if #available(iOS 26.0, *) {
            sendEditMessageButton.configuration                  = .prominentGlass()
            sendEditMessageButton.configuration?.image           = UIImage(systemName: "checkmark")
            sendEditMessageButton.tintColor                      = ColorScheme.sendMessageButtonBackgroundColor.withAlphaComponent(0.65)
            sendEditMessageButton.configuration?.baseForegroundColor = .white
            sendEditMessageButton.configuration?.cornerStyle     = .capsule
        } else {
            sendEditMessageButton.configuration                  = .filled()
            sendEditMessageButton.configuration?.image           = UIImage(systemName: "checkmark")
            sendEditMessageButton.configuration?.baseBackgroundColor = ColorScheme.sendMessageButtonBackgroundColor
        }
        if #available(iOS 26.0, *) {} else {
            sendEditMessageButton.clipsToBounds = true
        }
        sendEditMessageButton.isHidden                                  = true
        sendEditMessageButton.translatesAutoresizingMaskIntoConstraints = false
        sendEditMessageButton.adjustsImageSizeForAccessibilityContentSizeCategory = false 
        
        return sendEditMessageButton
    }

    static func makeScrollBadgeButton() -> UIButton
    {
        let scrollToBottomBtn = UIButton(type: .custom)

        let image = UIImage(named: "angle-arrow-down")
        let imageSize = ChatRoomInputBarMetrics.buttonSize - 20
        let targetSize = CGSize(width: imageSize, height: imageSize)
        let resizedImage = image?.resize(to: targetSize)

        if #available(iOS 26.0, *) {
            scrollToBottomBtn.configuration = .glass()
            scrollToBottomBtn.configuration?.image                 = resizedImage?.withRenderingMode(.alwaysTemplate)
            scrollToBottomBtn.configuration?.baseForegroundColor   = .systemGray
            scrollToBottomBtn.configuration?.cornerStyle           = .capsule
        } else {
            scrollToBottomBtn.configuration  = .bordered()

            scrollToBottomBtn.configuration?.image                 = resizedImage?.withRenderingMode(.alwaysTemplate)
            scrollToBottomBtn.configuration?.background.strokeColor = #colorLiteral(red: 0.470990181, green: 0.3475213647, blue: 0.4823801517, alpha: 1)
            scrollToBottomBtn.configuration?.background.strokeWidth = 0.5
            scrollToBottomBtn.configuration?.background.cornerRadius = ChatRoomInputBarMetrics.buttonSize / 2
            scrollToBottomBtn.configuration?.baseForegroundColor   = .systemGray
            scrollToBottomBtn.configuration?.baseBackgroundColor   = ColorScheme.messageTextFieldBackgroundColor
        }

        scrollToBottomBtn.translatesAutoresizingMaskIntoConstraints = false

        scrollToBottomBtn.isHidden = true
        scrollToBottomBtn.adjustsImageSizeForAccessibilityContentSizeCategory = false

        return scrollToBottomBtn
    }

    static func makeScrollBadgeLoadingIndicator() -> UIActivityIndicatorView
    {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.hidesWhenStopped = true
        spinner.color = .systemGray
        spinner.translatesAutoresizingMaskIntoConstraints = false
        return spinner
    }

    static func makeJoinChatRoomButton() -> UIButton
    {
        let joinButton = UIButton()
        joinButton.configuration                             = .plain()
        joinButton.configuration?.title                      = "Join"
        joinButton.configuration?.baseForegroundColor        = ColorScheme.actionButtonsTintColor
        joinButton.translatesAutoresizingMaskIntoConstraints = false
        
        var attributedTitle = AttributedString("Join")
        attributedTitle.font = UIFont.systemFont(ofSize: 18, weight: .semibold)
        joinButton.configuration?.attributedTitle = attributedTitle
        
        return joinButton
    }

    static func makeJoinActivityIndicator() -> NVActivityIndicatorView
    {
        let activityIndicator = NVActivityIndicatorView(frame: CGRect(x: 0, y: 0, width: 40, height: 40), type: .circleStrokeSpin, color: .link, padding: 2)
        activityIndicator.translatesAutoresizingMaskIntoConstraints = false
        return activityIndicator
    }

}

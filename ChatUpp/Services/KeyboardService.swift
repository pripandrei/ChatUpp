//
//  KeyboardService.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 9/17/25.
//

import UIKit


//MARK: - See FootNote.swift - [15]
class KeyboardService: NSObject
{
    static var shared = KeyboardService()
    
    var measuredSize: CGRect = CGRect.zero
    var isKeyboardVisible: Bool = false

    var keyboardHeight: CGFloat
    {
        return measuredSize.size.height
    }

    private func observeKeyboardNotifications()
    {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(self.keyboardFrameWillChange),
                                               name: UIResponder.keyboardWillChangeFrameNotification,
                                               object: nil)
    }

    /// Refreshes the tracked keyboard frame from a keyboard notification.
    /// Called directly by consumers right before they read the height, since
    /// observer callback order for the same notification is not guaranteed.
    func update(from notification: Notification)
    {
        guard let info = notification.userInfo,
              let value = info[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue
        else { return }
        
        applyFrame(value.cgRectValue)
    }

    @objc private func keyboardFrameWillChange(_ notification: Notification)
    {
        update(from: notification)
    }

    /// The keyboard's frame is tracked on every change, not measured once:
    /// its height is not constant while visible (emoji pickers, input mode
    /// switches, hardware / floating keyboards). The frame of a hide
    /// transition keeps the keyboard's height (only its origin moves
    /// offscreen), so the measured height stays valid for consumers that
    /// need it while the keyboard is down (sticker panel).
    private func applyFrame(_ frame: CGRect)
    {
        measuredSize = frame
        isKeyboardVisible = frame.minY < UIScreen.main.bounds.maxY
    }

    override init()
    {
        super.init()
        observeKeyboardNotifications()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }
}

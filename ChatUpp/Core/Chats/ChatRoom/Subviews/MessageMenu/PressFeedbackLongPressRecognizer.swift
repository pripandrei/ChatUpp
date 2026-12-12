//
//  PressFeedbackLongPressRecognizer.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 10/23/26.
//

import UIKit

// See FootNote.swift - [118]
final class PressFeedbackLongPressRecognizer: UILongPressGestureRecognizer
{
    var onTouchDown: (() -> Void)?
    // See FootNote.swift - [119]
    var onTouchUp: (() -> Void)?

    private var notifiedTouchDown = false

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent)
    {
        super.touchesBegan(touches, with: event)
        guard !notifiedTouchDown else { return }
        notifiedTouchDown = true
        onTouchDown?()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent)
    {
        super.touchesEnded(touches, with: event)
        onTouchUp?()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent)
    {
        super.touchesCancelled(touches, with: event)
        onTouchUp?()
    }

    override func reset()
    {
        super.reset()
        notifiedTouchDown = false
    }
}

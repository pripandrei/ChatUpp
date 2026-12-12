//
//  MessageMenuOption.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 10/22/26.
//

import UIKit

struct MessageMenuOption
{
    let title: String
    let image: UIImage?
    let isDestructive: Bool
    let action: () -> Void
}

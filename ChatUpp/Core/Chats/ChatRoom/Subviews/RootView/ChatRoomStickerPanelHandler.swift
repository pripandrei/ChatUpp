//
//  ChatRoomStickerPanelHandler.swift
//  ChatUpp
//

import UIKit
import Combine

/// Owns the text view trailing item and the sticker panel's presentation lifecycle.
final class ChatRoomStickerPanelHandler: NSObject
{
    private unowned let rootView: ChatRoomRootView

    private var textViewTrailingItem: UIButton!
    private(set) var textViewTrailingItemView: UIView!
    private var textViewTrailingItemHeightConstraint: NSLayoutConstraint?
    let trailingItemState = TrailingItemState()
    private(set) var stickerCollectionViewTopConstraint: NSLayoutConstraint?
    private(set) var stickerCollectionView: StickersPackCollectionView?
    private var retiredStickerPanels: [StickersPackCollectionView] = []

    init(rootView: ChatRoomRootView)
    {
        self.rootView = rootView
    }

    func setupTextViewTrailingItem()
    {
        let button = UIButton(type: .system)
        button.adjustsImageWhenHighlighted = false
        button.tintColor = ColorScheme.textFieldPlaceholderColor
        button.imageView?.contentMode = .scaleAspectFit
        button.addTarget(self, action: #selector(trailingItemTapped), for: .touchUpInside)

        self.textViewTrailingItem = button
        self.textViewTrailingItemView = button
        setTrailingItem(.stickerItem)

        rootView.inputBarContainer.addSubview(button)

        button.translatesAutoresizingMaskIntoConstraints = false

        textViewTrailingItemHeightConstraint = button.heightAnchor.constraint(equalToConstant: 23)
        NSLayoutConstraint.activate([
            textViewTrailingItemHeightConstraint!,
            button.widthAnchor.constraint(equalToConstant: 27),
            button.trailingAnchor.constraint(equalTo: rootView.messageTextView.trailingAnchor, constant: -10),
            button.centerYAnchor.constraint(equalTo: rootView.messageTextView.centerYAnchor),
        ])
    }

    @objc func trailingItemTapped()
    {
        let item = trailingItemState.item

        switch item
        {
        case .stickerItem:
            guard stickerCollectionView == nil else {
                rootView.messageTextView.resignFirstResponder()

                // See FootNote.swift - [148]
                if let panel = stickerCollectionView {
                    panel.setRenderingPaused(false)
                    UIView.animate(withDuration: 0.27, delay: 0,
                                   options: [.curveEaseInOut, .beginFromCurrentState]) {
                        panel.transform = .identity
                    }
                }

                setTrailingItem(.keyboardItem)
                return
            }
            initiateStickersViewSetup()
            rootView.contentOffsetSubject.send()
        case .keyboardItem: initiateKeyboardItem()
        }

        setTrailingItem(item == .keyboardItem ? .stickerItem : .keyboardItem)
    }

    private func initiateStickersViewSetup()
    {
        let stickerCollectionView = StickersPackCollectionView()
        rootView.addSubview(stickerCollectionView)
        self.stickerCollectionView = stickerCollectionView
        
        stickerCollectionView.translatesAutoresizingMaskIntoConstraints = false
        
        self.stickerCollectionViewTopConstraint = stickerCollectionView.topAnchor.constraint(equalTo: rootView.inputBarContainer.bottomAnchor, constant: -25)
        
        NSLayoutConstraint.activate([
            stickerCollectionViewTopConstraint!,
            stickerCollectionView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor, constant: 3),
            stickerCollectionView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: 1),
            stickerCollectionView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: -1),
        ])
        rootView.layoutIfNeeded()

        // See FootNote.swift - [149]
        if rootView.messageTextView.isFirstResponder
        {
            let distance = rootView.bounds.height - stickerCollectionView.frame.minY
            stickerCollectionView.transform = CGAffineTransform(translationX: 0, y: distance)
        }
    }

    private func initiateKeyboardItem()
    {
        // See FootNote.swift - [150]
        rootView.messageTextView.becomeFirstResponder()
    }

    private func setTrailingItem(_ item: MessageTextViewTrailingItem)
    {
        trailingItemState.item = item

        let image: UIImage?
        let imageHeight: CGFloat
        switch item
        {
        case .keyboardItem:
            image = UIImage(systemName: "keyboard")?.withRenderingMode(.alwaysTemplate)
            imageHeight = 17
        case .stickerItem:
            image = UIImage(named: "sticker_icon_5")?.withRenderingMode(.alwaysTemplate)
            imageHeight = 23
        }

        textViewTrailingItem.setImage(image, for: .normal)
        textViewTrailingItemHeightConstraint?.constant = imageHeight
    }

    func showStickerIcon() {
        setTrailingItem(.stickerItem)
    }

    func reconcileTrailingItemIcon()
    {
        if stickerCollectionView != nil && !rootView.messageTextView.isFirstResponder {
            setTrailingItem(.keyboardItem)
        } else {
            setTrailingItem(.stickerItem)
        }
    }

    func removeStickerView()
    {
        guard let panel = stickerCollectionView else { return }
        stickerCollectionView = nil
        panel.removeFromSuperview()

        // See FootNote.swift - [143]
        guard rootView.tableView.isTracking || rootView.tableView.isDragging || rootView.tableView.isDecelerating else { return }
        retiredStickerPanels.append(panel)
    }

    func releaseRetiredStickerPanelsIfIdle()
    {
        guard !rootView.tableView.isTracking, !rootView.tableView.isDragging, !rootView.tableView.isDecelerating else { return }
        retiredStickerPanels.removeAll()
    }
}

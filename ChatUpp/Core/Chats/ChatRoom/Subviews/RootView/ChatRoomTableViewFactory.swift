//
//  ChatRoomTableViewFactory.swift
//  ChatUpp
//

import UIKit
import SkeletonView

/// Builds and configures the chat room's message table view.
enum ChatRoomTableViewFactory
{
    static func makeTableView(backgroundImage: UIImage) -> UITableView
    {
        
        let tableView                           = UITableView()
        tableView.backgroundColor               = ColorScheme.appBackgroundColor
        tableView.contentInset                  = UIEdgeInsets(top: 0, left: 0, bottom: 85, right: 0)
        tableView.verticalScrollIndicatorInsets = UIEdgeInsets(top: 0, left: 0, bottom: 85, right: 0)
        tableView.separatorStyle                = .none
        tableView.sectionHeaderTopPadding       = 0
        
        // See FootNote.swift - [139]
        if #available(iOS 26.0, *) {
            tableView.topEdgeEffect.isHidden = true
        }
        
        tableView.estimatedRowHeight            = UITableView.automaticDimension
        tableView.rowHeight                     = UITableView.automaticDimension
        tableView.isSkeletonable                = true
        tableView.indicatorStyle                = .white
        
        tableView.backgroundView = createBackgroundView(image: backgroundImage)
        createBackgroundBlurEffect(for: tableView.backgroundView!)
        
        registerCells(for: tableView)
        
        return tableView
    }

    private static func registerCells(for tableView: UITableView)
    {
        tableView.register(TextImageMessageCell.self,
                           forCellReuseIdentifier: ReuseIdentifire.ConversationTableCell.textImageMessage.identifire)
        tableView.register(StickerMessageCell.self,
                           forCellReuseIdentifier:  ReuseIdentifire.ConversationTableCell.stickerMessage.identifire)
        tableView.register(VoiceMessageCell.self,
                           forCellReuseIdentifier: ReuseIdentifire.ConversationTableCell.voiceMessage.identifire)
        tableView.register(SkeletonViewCell.self,
                           forCellReuseIdentifier: ReuseIdentifire.ConversationTableCell.messageSekeleton.identifire)
        tableView.register(SectionDateHeaderView.self,
                           forHeaderFooterViewReuseIdentifier: ReuseIdentifire.HeaderFooter.footer.identifire)
        tableView.register(UnseenMessagesTitleTableViewCell.self,
                           forCellReuseIdentifier: ReuseIdentifire.ConversationTableCell.unseenTitle.identifire)
        tableView.register(MessageEventCell.self,
                           forCellReuseIdentifier: ReuseIdentifire.ConversationTableCell.eventMessage.identifire)
    }

    private static func createBackgroundView(image: UIImage) -> UIView
    {
        let view = UIView()
        let backgroundImageView = UIImageView(image: image)
        backgroundImageView.contentMode = .scaleAspectFill
        backgroundImageView.frame = view.bounds
        backgroundImageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(backgroundImageView)
        return view
    }

    private static func createBackgroundBlurEffect(for imageView: UIView)
    {
        let blurEffect = UIBlurEffect(style: .systemMaterialDark)
        let blurEffectView = UIVisualEffectView(effect: blurEffect)
        blurEffectView.alpha = 0.2
        blurEffectView.frame = imageView.bounds
        blurEffectView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        imageView.addSubview(blurEffectView)
    }

    static func resizeImage(_ image: UIImage, to size: CGSize) -> UIImage
    {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

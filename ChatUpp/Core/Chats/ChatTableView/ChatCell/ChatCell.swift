//
//  ConversationCell.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 9/7/23.
//

import UIKit
import SkeletonView
import Combine
import Kingfisher
import YYText

class ChatCell: UITableViewCell
{
    private var messageLableTrailingToBadgeCounter: NSLayoutConstraint!
    private var cellViewModel: ChatCellViewModel!
    private var messageLable = CustomMessageLabel()
    private var nameLabel = UILabel()
    private var profileImage = UIImageView()
    private var dateLable = UILabel()
    private var unreadMessagesBadgeLabel = UnseenMessagesBadge()
    private var onlineStatusCircleView = UIView()
    private var onlineStatusBorderView = UIView()
    private var seenStatusMark: YYLabel = YYLabel()
    private var separatorView = UIView()
    
    private var subscriptions = Set<AnyCancellable>()
    
    private var traillingItemsConstant: CGFloat = -17.0
    
    //MARK: - LIFECYCLE
    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        
        self.isSkeletonable = true
        contentView.isSkeletonable = true
        
        let cellBackground = UIView()
        cellBackground.backgroundColor = ColorScheme.cellSelectionBackgroundColor
        self.selectedBackgroundView = cellBackground
        self.backgroundColor = .clear
        
        setupUI()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    deinit {
//        print("chatCell was deinit =====")
    }
    
    override func layoutSubviews()
    {
        super.layoutSubviews()
        updateProfileImageCornerRadius()
        onlineStatusCircleView.layer.cornerRadius = onlineStatusCircleView.bounds.width / 2
        onlineStatusBorderView.layer.cornerRadius = onlineStatusBorderView.bounds.width / 2
        
    }
    
    //MARK: - CELL CONFIGURATION
    
    override func prepareForReuse()
    {
        super.prepareForReuse()
        cleanup()
    }
    
    func cleanup() {
        
        self.nameLabel.text = nil
        self.profileImage.image = nil
        self.messageLable.attributedText = nil
        self.dateLable.text = nil
//        self.unreadMessagesBadgeLabel.unseenCount = 0
        self.unreadMessagesBadgeLabel.text = ""
        seenStatusMark.attributedText = nil
        subscriptions.forEach { cancel in
            cancel.cancel()
        }
        subscriptions.removeAll()
        cellViewModel = nil
        onlineStatusCircleView.isHidden = true
        onlineStatusBorderView.isHidden = true
    }

    
    func configure(viewModel: ChatCellViewModel)
    {
        self.cellViewModel = viewModel

        setupTitleForNameLabel()
        configureRecentMessage(cellViewModel.recentMessage)
        setUnreadMessageCount(cellViewModel.unreadMessageCount ?? 0)
//        setOnlineStatusActivity()
        setImage()
        setupBinding()
    }
    
    private func setupTitleForNameLabel()
    {
        let title = cellViewModel.chat.isGroup ?
        cellViewModel.chat.name : cellViewModel.chatUser?.name
       
        if let title = title {
            self.nameLabel.text = title
            SkeletonAnimationAppearance.stopSkeletonAnimation(for: self.nameLabel)
        }
        else {
            SkeletonAnimationAppearance.initiateSkeletonAnimation(for: self.nameLabel)
        }
    }
    
//    private func setOnlineStatusActivity(status: Bool)
//    {
        // set back after firebase functions will be active
//        if let activeStatus = cellViewModel.chatUser?.isActive {
//            onlineStatusCircleView.isHidden = !activeStatus
//            onlineStatusBorderView.isHidden = !activeStatus
//        }
//    }
    
    private func setUnreadMessageCount(_ count: Int) {
        //        guard let _ = cellViewModel.recentMessage else {return}
        
        unreadMessagesBadgeLabel.backgroundColor = ColorScheme.unseenMessagesBadgeBackgroundColor
        
        let shouldShowUnreadCount = count > 0
        unreadMessagesBadgeLabel.isHidden = !shouldShowUnreadCount
        messageLableTrailingToBadgeCounter.isActive = shouldShowUnreadCount
        
        if shouldShowUnreadCount {
            unreadMessagesBadgeLabel.text = "\(count)"
        }
    }
    
    private func getMessageSeenStatusAttribute() -> NSAttributedString?
    {
        guard let message = cellViewModel.recentMessage else {return nil}
        if (message.type == .text && message.messageBody.isEmpty) {return nil} // no message
        
        let isSeen = message.messageSeen ?? (message.seenBy.count > 1)

//        let iconSize = isSeen ? CGSize(width: 17, height: 13) : CGSize(width: 13, height: 14)
        let iconSize = isSeen ? CGSize(width: 17, height: 12) : CGSize(width: 13, height: 13)
        
        let seenStatusIcon = isSeen ? SeenStatusIcon.double.rawValue : SeenStatusIcon.single.rawValue
        
        guard let seenStatusIconImage = SeenStatusIconStorage.image(named: seenStatusIcon,
                                                                  size: iconSize,
                                                                  color: ColorScheme.actionButtonsTintColor) else {return nil}
        
        let imageAttributedString = NSMutableAttributedString.yy_attachmentString(withContent: seenStatusIconImage, contentMode: .center, attachmentSize: seenStatusIconImage.size, alignTo: UIFont(name: "Helvetica", size: 4)!, alignment: .center)
        
        return imageAttributedString
    }
    
    private func configureRecentMessage(_ message: Message?)
    {
        if !cellViewModel.isRecentMessagePresent
        {
            SkeletonAnimationAppearance.stopSkeletonAnimation(for: self.messageLable, self.dateLable)
            self.messageLable.attributedText = nil
            return
        }
        
        if let message = message
        {
            SkeletonAnimationAppearance.stopSkeletonAnimation(for: self.messageLable, self.dateLable)
            self.messageLable.attributedText = setAttributedText(for: message)
            self.dateLable.text = message.timestamp.formattedAsCompactDate()
            
            setSeenStatusAttribute()
        } else {
            SkeletonAnimationAppearance.initiateSkeletonAnimation(
                for: self.messageLable, self.dateLable
            )
        }
    }
    
    private func setSeenStatusAttribute()
    {
        if cellViewModel.isAuthUserSenderOfRecentMessage
        {
            seenStatusMark.attributedText = getMessageSeenStatusAttribute()
        } else {
            seenStatusMark.attributedText = nil
        }
    }
    
    private func setAttributedText(for message: Message) -> NSAttributedString?
    {
        switch message.type
        {
        case .text:
            return NSAttributedString(string: message.messageBody)

        case .title:
            let name = "\(cellViewModel.authenticatedUser?.name ?? "")"
            return NSAttributedString(string: "\(name) " + message.messageBody)
            
        case .imageText:
            return attributedImageMessage(path: message.imagePath, text: message.messageBody)

        case .image:
            return attributedImageMessage(path: message.imagePath)

        case .audio:
            return NSAttributedString(string: "Voice Message")
            
        case .sticker:
            guard let name = message.sticker,
                  let data = cellViewModel.getStickerThumbnail(name: name + "_thumbnail") else { return nil }
            let attachment = setAttributedImageAttachment(data)
            attachment.append(NSAttributedString(string: " Sticker"))
            return attachment

        default:
            return nil
        }
    }
    
    private func attributedImageMessage(path: String?, text: String? = nil) -> NSAttributedString?
    {
        guard let path = path?.addSuffix("small"),
              let data = cellViewModel.retrieveMessageImageData(path) else { return nil }
        let attachment = setAttributedImageAttachment(data)
        if let text { attachment.append(NSAttributedString(string: " \(text)")) }
        return attachment
    }

    
    private func setAttributedImageAttachment(_ imageData: Data) -> NSMutableAttributedString
    {
        let image = UIImage(data: imageData)
        
        let attachment = NSTextAttachment()
        attachment.image = image
        
        let imageSize = CGSize(width: 20, height: 20)
        attachment.bounds = CGRect(origin: .zero, size: imageSize)
        
        return NSMutableAttributedString(attachment: attachment)
    }
    
    //MARK: - Binding
    
    private func setupBinding()
    {
        cellViewModel.profileImageDataSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] imageData in
                guard let self = self else {return}
                if let image = imageData {
                    self.profileImage.image = UIImage(data: image)
                    SkeletonAnimationAppearance.stopSkeletonAnimation(for: self.profileImage)
                    self.updateProfileImageCornerRadius()
                } else {
                    self.setImage()
                }
            }.store(in: &subscriptions)
        
        cellViewModel.$chatUser
            .receive(on: DispatchQueue.main)
            .sink { [weak self] member in
                guard let self else {return}
                
                if let member = member
                {
                    SkeletonAnimationAppearance.stopSkeletonAnimation(for: self.nameLabel)
                    
                    if self.nameLabel.text != member.name {
                        self.nameLabel.text = member.name
                    }
//                    self.setOnlineStatusActivity()
                }
            }.store(in: &subscriptions)
        
        if !cellViewModel.chat.isGroup
        {
            cellViewModel.$isParticipantActive
                .receive(on: DispatchQueue.main)
                .sink { [weak self] isActive in
                    guard let self else {return}
                    guard let isActive else {return}
                    
                    self.onlineStatusCircleView.isHidden = !isActive
                    self.onlineStatusBorderView.isHidden = !isActive
                }.store(in: &subscriptions)
        }
        
        cellViewModel.$chat
            .receive(on: DispatchQueue.main)
            .sink { [weak self] chat in
                guard let self else {return}
                if chat.isGroup {
                    SkeletonAnimationAppearance.stopSkeletonAnimation(for: self.nameLabel)
                    self.nameLabel.text = chat.name
                }
            }.store(in: &subscriptions)
        
        cellViewModel.$recentMessage
            .receive(on: DispatchQueue.main)
            .sink { [weak self] message in
                guard let self = self else {return}
                self.configureRecentMessage(message)
            }.store(in: &subscriptions)
        
        cellViewModel.$unreadMessageCount
            .receive(on: DispatchQueue.main)
            .sink { [weak self] count in
                guard let self = self else {return}
                guard let count = count else {return}
                
                SkeletonAnimationAppearance.stopSkeletonAnimation(for: unreadMessagesBadgeLabel)
                setUnreadMessageCount(count)
            }.store(in: &subscriptions)
    }
    
    //MARK: - Image setup

    /// Avatar is fixed-size (63.2pt for the 80pt chat row), so its circular
    /// radius is constant. Re-asserted before starting and after stopping the
    /// avatar skeleton: SkeletonView saves layer.cornerRadius when the
    /// skeleton starts and restores that value when it hides, which is 0 if
    /// the skeleton started before the first layout — rendering the image
    /// square until the next layout pass. skeletonCornerRadius is the radius
    /// SkeletonView draws its skeleton mask with (default 0 = square).
    private func updateProfileImageCornerRadius()
    {
        let radius: CGFloat = profileImage.bounds.width > 0 ? profileImage.bounds.width / 2 : 31.6
        profileImage.layer.cornerRadius = radius
        profileImage.skeletonCornerRadius = Float(radius)
        profileImage.clipsToBounds = true
    }
    
    private func setImage()
    {
        let chat = cellViewModel.chat
        
        // Case 1: Non-group chat with no user
        guard chat.isGroup || cellViewModel.chatUser != nil else {
            updateProfileImageCornerRadius()
            SkeletonAnimationAppearance.initiateSkeletonAnimation(for: profileImage)
            return
        }
        
        // Case 2: No thumbnail path → set default image
        guard let _ = cellViewModel.profileImageThumbnailPath else {
            profileImage.image = UIImage(
                named: chat.isGroup ? "default_group_photo" : "default_profile_photo"
            )
            SkeletonAnimationAppearance.stopSkeletonAnimation(for: profileImage)
            updateProfileImageCornerRadius()
            return
        }
        
        // Case 3: Try cache → set image if found, otherwise skeleton
        if let imageData = cellViewModel.retrieveChatAvatarFromCache() {
            profileImage.image = UIImage(data: imageData)
            SkeletonAnimationAppearance.stopSkeletonAnimation(for: profileImage)
            updateProfileImageCornerRadius()
        } else {
            updateProfileImageCornerRadius()
            SkeletonAnimationAppearance.initiateSkeletonAnimation(for: profileImage)
        }
    }
}


//MARK: - UI SETUP
extension ChatCell {
    
    private func setupUI()
    {
        contentView.addSubviews(
            unreadMessagesBadgeLabel,
            messageLable,
            nameLabel,
            profileImage,
            dateLable,
            seenStatusMark,
            onlineStatusBorderView,
            separatorView
        )
        
        setupProfileImage()
        setMessageLable()
        setNameLabel()
        setDateLable()
        setupUnreadMessagesCountLabel()
        createOnlineStatusView()
        setupSeenStatusMark()
        setupSeparatorView()
//        Utilities.initiateSkeletonAnimation(for: self)
    }

    private func setupSeparatorView()
    {
        separatorView.backgroundColor = ColorScheme.separatorIndicatorColor.withAlphaComponent(0.4)
        separatorView.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            separatorView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 81),
            separatorView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -17),
            separatorView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            separatorView.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale)
        ])
    }

    private func createOnlineStatusView()
    {
        onlineStatusBorderView.addSubview(onlineStatusCircleView)
        
        onlineStatusBorderView.backgroundColor = ColorScheme.appBackgroundColor
        onlineStatusBorderView.clipsToBounds = true
        onlineStatusBorderView.isHidden = true
        onlineStatusBorderView.translatesAutoresizingMaskIntoConstraints = false
        
        onlineStatusCircleView.backgroundColor = #colorLiteral(red: 0.4666666687, green: 0.7647058964, blue: 0.2666666806, alpha: 1)
        onlineStatusCircleView.clipsToBounds = true
        onlineStatusCircleView.isHidden = true
        onlineStatusCircleView.translatesAutoresizingMaskIntoConstraints = false
        
        NSLayoutConstraint.activate([
            onlineStatusBorderView.widthAnchor.constraint(equalToConstant: 16),
            onlineStatusBorderView.heightAnchor.constraint(equalToConstant: 16),
            onlineStatusBorderView.trailingAnchor.constraint(equalTo: profileImage.trailingAnchor, constant: 2),
            onlineStatusBorderView.bottomAnchor.constraint(equalTo: profileImage.bottomAnchor, constant: -1),
            
            onlineStatusCircleView.widthAnchor.constraint(equalToConstant: 12),
            onlineStatusCircleView.heightAnchor.constraint(equalToConstant: 12),
            onlineStatusCircleView.centerXAnchor.constraint(equalTo: onlineStatusBorderView.centerXAnchor),
            onlineStatusCircleView.centerYAnchor.constraint(equalTo: onlineStatusBorderView.centerYAnchor),
        ])
    }
    
    private func setupUnreadMessagesCountLabel() {

        unreadMessagesBadgeLabel.textColor = ColorScheme.textFieldTextColor
        unreadMessagesBadgeLabel.font = UIFont(name: "Helvetica", size: 14)
        unreadMessagesBadgeLabel.textAlignment = .center
        unreadMessagesBadgeLabel.isSkeletonable = true

        unreadMessagesBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        
        unreadMessagesBadgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        unreadMessagesBadgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        
        NSLayoutConstraint.activate([
            unreadMessagesBadgeLabel.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: traillingItemsConstant),
//            unreadMessagesBadgeLabel.bottomAnchor.constraint(equalTo: self.bottomAnchor, constant: -12),
            unreadMessagesBadgeLabel.topAnchor.constraint(equalTo: dateLable.bottomAnchor,
                                                          constant: 12),
        ])
    }
    
    private func setMessageLable()
    {
        messageLable.font = UIFont(descriptor: .preferredFontDescriptor(withTextStyle: .title2), size: 14)
        messageLable.textColor = #colorLiteral(red: 0.5970802903, green: 0.5856198668, blue: 0.6014393568, alpha: 1)
        messageLable.backgroundColor = .clear
        messageLable.textAlignment = .left
        messageLable.numberOfLines = 2
        
        messageLable.isSkeletonable = true
        messageLable.linesCornerRadius = 4
        messageLable.skeletonTextLineHeight = .fixed(10)
        messageLable.skeletonTextNumberOfLines = .custom(2)
        
        configureMessageLableConstraints()
    }
    
    private func configureMessageLableConstraints() {
        messageLable.translatesAutoresizingMaskIntoConstraints = false
        
        let messageLableTrailingToParent = messageLable.trailingAnchor.constraint(equalTo: self.trailingAnchor,
                                                                                  constant: traillingItemsConstant)
        messageLableTrailingToParent.priority = .defaultHigh
        
        self.messageLableTrailingToBadgeCounter = messageLable.trailingAnchor.constraint(equalTo: unreadMessagesBadgeLabel.leadingAnchor, constant: -10)
        
        messageLable.setContentHuggingPriority(.defaultLow, for: .horizontal)
        messageLable.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
         
        NSLayoutConstraint.activate([
            messageLable.topAnchor.constraint(equalTo: self.topAnchor, constant: self.bounds.height * 0.65),
            messageLable.leadingAnchor.constraint(equalTo: self.profileImage.trailingAnchor, constant: 10),
            messageLableTrailingToParent,
            messageLableTrailingToBadgeCounter,
            messageLable.heightAnchor.constraint(equalToConstant: 37)
        ])
    }
    
    private func setNameLabel() {
//        contentView.addSubview(nameLabel)
        nameLabel.textColor = #colorLiteral(red: 0.8956019878, green: 1, blue: 1, alpha: 1)
        nameLabel.font = UIFont(descriptor: .preferredFontDescriptor(withTextStyle: .headline), size: 17)
        
        
        nameLabel.isSkeletonable = true
        nameLabel.linesCornerRadius = 4
        nameLabel.skeletonTextLineHeight = .fixed(10)
        nameLabel.skeletonTextNumberOfLines = .custom(1)
        
        setNameLableConstraints()
    }
    
    private func setNameLableConstraints() {
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        
        NSLayoutConstraint.activate([
            nameLabel.topAnchor.constraint(equalTo: self.topAnchor, constant: 7),
            nameLabel.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: -80),
            nameLabel.bottomAnchor.constraint(equalTo: messageLable.topAnchor, constant: -1),
            nameLabel.leadingAnchor.constraint(equalTo: self.profileImage.trailingAnchor, constant: 10)
        ])
    }
    
    private func setupProfileImage()
    {
//        contentView.addSubview(profileImage)
//        profileImage.layer.cornerRadius = self.bounds.size.width * 0.09
        profileImage.clipsToBounds = true
        profileImage.isSkeletonable = true
        // Circular from init: configure() may start the avatar skeleton
        // before the first layoutSubviews, when bounds are still .zero.
        updateProfileImageCornerRadius()
        
        setProfileImageConstraints()
    }
    
    private func setProfileImageConstraints()
    {
        profileImage.translatesAutoresizingMaskIntoConstraints = false
        
        NSLayoutConstraint.activate([
            profileImage.leadingAnchor.constraint(equalTo: self.leadingAnchor, constant: 10),
            profileImage.centerYAnchor.constraint(equalTo: self.centerYAnchor),
//            profileImage.topAnchor.constraint(equalTo: self.topAnchor, constant: 7),
//            profileImage.bottomAnchor.constraint(equalTo: self.bottomAnchor, constant:  -7),
            // Fixed size for the fixed 80pt chat row (was contentView height * 0.79):
            // a bounds-derived size is .zero in early layout passes before the
            // table is laid out, which also zeroed the corner radius.
            profileImage.heightAnchor.constraint(equalToConstant: 63.2),
            profileImage.widthAnchor.constraint(equalTo: profileImage.heightAnchor)
        ])
    }
    
    private func setDateLable() {
//        contentView.addSubview(dateLable)
        
        dateLable.font = UIFont(descriptor: .preferredFontDescriptor(withTextStyle: .title3), size: 14)
        dateLable.textColor = #colorLiteral(red: 0.6390894651, green: 0.6514347792, blue: 0.6907400489, alpha: 1)
        dateLable.textAlignment = .right
        dateLable.adjustsFontSizeToFitWidth = true
        
        dateLable.isSkeletonable = true
        dateLable.linesCornerRadius = 4
        dateLable.skeletonTextLineHeight = .fixed(10)
        dateLable.skeletonTextNumberOfLines = .custom(1)
        
        setDateLableConstraints()
    }
    
    private func setDateLableConstraints() {
        dateLable.translatesAutoresizingMaskIntoConstraints = false
        
        NSLayoutConstraint.activate([
            dateLable.topAnchor.constraint(equalTo: self.topAnchor, constant: 8),
            dateLable.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: traillingItemsConstant),
//            dateLable.leadingAnchor.constraint(equalTo: messageLable.trailingAnchor, constant: 6),
//            dateLable.heightAnchor.constraint(equalTo: self.heightAnchor, multiplier: 0.25)
        ])
    }
    
    private func setupSeenStatusMark()
    {
//        contentView.addSubview(seenStatusMark)
        
        seenStatusMark.font = UIFont(name: "Helvetica", size: 8)
        seenStatusMark.translatesAutoresizingMaskIntoConstraints = false
        
        NSLayoutConstraint.activate([
            seenStatusMark.topAnchor.constraint(equalTo: self.topAnchor, constant: 6),
            seenStatusMark.trailingAnchor.constraint(equalTo: dateLable.leadingAnchor, constant: -7),
        ])
    }
}

extension ChatCell {
    class CustomMessageLabel: UILabel {
        override func drawText(in rect: CGRect) {
            var targetRect = textRect(forBounds: rect, limitedToNumberOfLines: numberOfLines)
            targetRect.origin.y = 2
            targetRect.origin.x = 2
            super.drawText(in: targetRect)
        }
    }
}


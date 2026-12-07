//
//  MessageNotificationView.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 8/17/25.
//

import SwiftUI

struct MessageNotificationBannerView: View
{
    @ObservedObject var viewModel: MessageNotificationBannerViewModel
    @State private var dragOffset: CGFloat = 0
    @State private var isDragging = false
    
    var body: some View
    {
        HStack(spacing: 0)
        {
            let avatarImage = viewModel.messageBannerData.avatar
                .flatMap { UIImage(data: $0) } ?? UIImage(named: viewModel.defaultImageName)!
            
            Image(uiImage: avatarImage)
                .resizable()
                .frame(width: 60, height: 60)
                .clipShape(Circle())
            
            VStack(alignment: .leading)
            {
                Text(viewModel.messageBannerData.titleName)
                    .font(.system(size: 18,
                                  weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                
//                Text(viewModel.messageBannerData.message.messageBody)
                Text(viewModel.messageText)
                    .font(.system(size: 16,
                                  weight: .medium))
                    .foregroundStyle(Color.white)
                    .lineLimit(2)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 0)
            
            Spacer()
            
            if let contentImage = viewModel.messageBannerData.contentThumbnail
                .flatMap({ UIImage(data: $0) })
//                ?? UIImage(named: "default_profile_photo")!
            {
                Image(uiImage: contentImage)
                    .resizable()
                    .frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .frame(
            width: UIScreen.main.bounds.width - 40,
            height: 60,
            alignment: .leading)
        .padding(.all, 10)
        .modifier(MessageBannerBackground())
        .offset(y: dragOffset)
        .contentShape(Rectangle())
        .onTapGesture {
            self.viewModel.onTap?()
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !isDragging {
                        isDragging = true
                        viewModel.onDragBegan?()
                    }
                    dragOffset = min(0, value.translation.height)
                }
                .onEnded { value in
                    isDragging = false
                    if value.translation.height < -50 {
                        viewModel.onSwipeUp?()
                    } else {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            dragOffset = 0
                        }
                        viewModel.onDragCancelled?()
                    }
                }
        )
    }
}

private struct MessageBannerBackground: ViewModifier
{
    func body(content: Content) -> some View
    {
        if #available(iOS 26.0, *)
        {
            content
                .glassEffect(.regular, in: .rect(cornerRadius: 20))
        }
        else
        {
            content
                .background(Color(ColorScheme.navigationBarBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .shadow(color: .black, radius: 1, x: 0, y: 0)
        }
    }
}

#Preview {
    let chat = Chat()
    let message = Message(id: "", messageBody: "test", senderId: "", timestamp: .now, messageSeen: false, seenBy: [], isEdited: false, imagePath: nil, imageSize: nil, repliedTo: nil, type: .image, sticker: "nil")
    
    let imageData = UIImage(named: "testPath")?.pngData()
    
    let data = MessageBannerData(chat: chat, message: message, avatar: nil, titleName: "Avatar Aang plus catara", contentThumbnail: imageData)
    let viewModel = MessageNotificationBannerViewModel(messageBannerData: data)
    MessageNotificationBannerView(viewModel: viewModel)
}

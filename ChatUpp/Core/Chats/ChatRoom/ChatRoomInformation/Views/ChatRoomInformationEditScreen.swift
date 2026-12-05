//
//  ChatRoomIformationEditScreen.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 3/24/25.
//

import SwiftUI
import PhotosUI

struct ChatRoomInformationEditScreen: View
{
    @Environment(\.dismiss) private var dismiss
    
//    @ObservedObject var viewModel: ChatRoomInformationEditViewModel
    @StateObject private var viewModel: ChatRoomInformationEditViewModel
    @State private var photoPickerItem: PhotosPickerItem?
    @State private var imageDataContainer: IdentifiableItem<Data>?
    @State private var isLoading: Bool = false
    @State private var showDeleteGroupAlert: Bool = false
    @Binding private var refreshID: UUID
    
    init(chat: Chat, refreshID: Binding<UUID>)
    {
        let viewModel = ChatRoomInformationEditViewModel(conversation: chat)
        self._viewModel = .init(wrappedValue: viewModel)
        self._refreshID = refreshID
    }
    
    var body: some View
    {
        ZStack {
            List {
                Section {
                    ForEach(EditOptionFields.allCases) { option in
                        switch option {
                        case .title:
                            textField($viewModel.groupTitle,
                                      placeholder: option.placeHolder)
                        case .groupInfo:
                            textField($viewModel.groupDescription,
                                      placeholder: option.placeHolder)
                        }
                    }
                } header: {
                    headerView()
                }
                .listRowBackground(Color(ColorScheme.listCellBackgroundColor))
                
                if viewModel.isGroupCreator {
                    Section {
                        deleteGroupButton()
                    }
                    .listRowBackground(Color(ColorScheme.listCellBackgroundColor))
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(ColorScheme.appBackgroundColor))
            .toolbar {
                toolbarContent()
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .listSectionSpacingIfAvailable(10)
        }
        .isLoading(isLoading)
        .alert("Delete group", isPresented: $showDeleteGroupAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                Task {
                    self.isLoading = true
                    do {
                        try await viewModel.deleteGroup()
                    } catch {
                        print("Error while deleting group: \(error)")
                    }
                    self.isLoading = false
                    dismiss()
                    Utilities.windowRoot?.navigationController?.popToRootViewController(animated: true)
                }
            }
        } message: {
            Text("Are you sure you want to delete this group? This action cannot be undone.")
        }
    }
}


//MARK: - Edit Option Fields
extension ChatRoomInformationEditScreen
{
    enum EditOptionFields: String, Identifiable, CaseIterable
    {
        case title
        case groupInfo
        
        var id: String {
            return rawValue
        }
        
        var placeHolder: String {
            switch self {
            case .title: return rawValue.capitalized
            case .groupInfo: return "Description"
            }
        }
    }
}

//MARK: - Delete group
extension ChatRoomInformationEditScreen
{
    private func deleteGroupButton() -> some View {
        Button {
            showDeleteGroupAlert = true
        } label: {
            Text("Delete Group")
                .font(.body)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}

private extension View
{
    @ViewBuilder
    func listSectionSpacingIfAvailable(_ spacing: CGFloat) -> some View {
        if #available(iOS 17.0, *) {
            self.listSectionSpacing(spacing)
        } else {
            self
        }
    }
}

//MARK: - Header view
extension ChatRoomInformationEditScreen
{
    private func headerView() -> some View {
        VStack {
            groupImage()
            setNewPhotoButton()
        }
        .onChange(of: photoPickerItem) { _ in
            Task {
                if let selectedImageData = await extractImageData() {
                    self.imageDataContainer = IdentifiableItem(item: selectedImageData)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 10)
        .sheet(item: $imageDataContainer) { item in
            CropViewControllerRepresentable(imageData: item.item, imageRepositoryRepresentable: viewModel)
        }
    }
    
    private func setNewPhotoButton() -> some View {
        Button {
            
        } label: {
            PhotosPicker(selection: $photoPickerItem, photoLibrary: .shared()) {
                Text("Set New Photo")
                    .font(.body)
                    .fontWeight(.medium)
                    .textCase(nil)
                    .foregroundStyle(Color(ColorScheme.actionButtonsTintColor))
            }
        }.buttonStyle(.plain)
    }
    
    private func groupImage() -> some View
    {
        let imageSize = 120.0
        
        return ZStack
        {
            if let imageFromRepository = viewModel.imageSampleRepository?.samples[.original],
                let image = UIImage(data: imageFromRepository)
            {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: imageSize, height: imageSize)
                    .clipShape(.circle)
            }
            else if let imageData = viewModel.retrieveImageData(),
               let image = UIImage(data: imageData)
            {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: imageSize, height: imageSize)
                    .clipShape(.circle)
            }
            else {
                Image("default_group_photo")
                    .resizable()
                    .scaledToFill()
                    .frame(width: imageSize, height: imageSize)
                    .clipShape(.circle)
            }
        }
    }
}

//MARK: - Header image functions
extension ChatRoomInformationEditScreen
{
    private func extractImageData() async -> Data? {
        do {
            return try await photoPickerItem?.loadTransferable(type: Data.self)
        } catch {
            print("Error extracting image data from picker item: \(error)")
            return nil
        }
    }
}

//MARK: - Toolbar content
extension ChatRoomInformationEditScreen
{
    @ToolbarContentBuilder
    private func toolbarContent() -> some ToolbarContent
    {
        ToolbarItem(placement: .topBarTrailing) {
            saveButton()
        }
        
        ToolbarItem(placement: .topBarLeading) {
            cancelButton()
        }
    }
    
    private func cancelButton() -> some View
    {
        Button {
            dismiss()
        } label: {
            Text("Cancel")
                .font(.system(size: 16))
                .bold()
                .foregroundStyle(Color(ColorScheme.actionButtonsTintColor))
        }
    }
    
    private func saveButton() -> some View
    {
        Button {
            Task {
                do {
                    self.isLoading = true
                    let editedStatus = try await viewModel.saveEditedData()
                    editedStatus == .changed ? (refreshID = UUID()) : ()
                } catch {
                    print("Error while saving edited data: \(error)")
                }
                self.isLoading = false
                dismiss()
            }
        } label: {
            Text("Save")
                .font(.system(size: 16))
                .bold()
                .foregroundStyle(Color(ColorScheme.actionButtonsTintColor))
        }
    }
}

#Preview
{
    let chat = Chat(id: "CB3C83A8-2638-46EA-BE6B-A7274C08ED4E", participants: [ChatParticipant(userID: "DESg2qjjJPP20KQDWfKpJJnozv53", unseenMessageCount: 0)], recentMessageID: "Group created")
    
    ChatRoomInformationEditScreen(chat: chat, refreshID: .constant(UUID()))
}

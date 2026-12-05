//
//  AddGroupMembersScreen.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 12/5/25.
//

import SwiftUI

struct AddGroupMembersScreen: View
{
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: AddGroupMembersViewModel
    @FocusState private var isSearchFocused: Bool
    
    init(chat: Chat)
    {
        self._viewModel = StateObject(wrappedValue: AddGroupMembersViewModel(chat: chat))
    }
    
    var body: some View
    {
        NavigationStack {
            List {
                if viewModel.showSelectedUsers
                {
                    SelectedGroupMembersView(selectedMembers: $viewModel.selectedUsers)
                        .listRowBackground(Color(ColorScheme.listCellBackgroundColor))
                }
                
                Section {
                    if viewModel.usersToShow.isEmpty && !viewModel.isSearching
                    {
                        Text("No users found")
                            .font(.system(size: 16))
                            .foregroundStyle(.gray)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .listRowBackground(Color(ColorScheme.listCellBackgroundColor))
                    }

                    ForEach(viewModel.usersToShow) { user in
                        Button {
                            viewModel.toggleUserSelection(user)
                        } label: {
                            rowView(for: user)
                        }.buttonStyle(.plain)
                            .listRowBackground(Color(ColorScheme.listCellBackgroundColor))
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(ColorScheme.appBackgroundColor))
            .animation(.easeInOut, value: viewModel.showSelectedUsers)
            .safeAreaInset(edge: .top, spacing: 0) {
                searchBar()
            }
            .foregroundStyle(Color(ColorScheme.textFieldTextColor))
            .toolbar {
                toolbarContent()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .onDisappear {
                isSearchFocused = false
            }
            .onChange(of: viewModel.searchText, { oldValue, newValue in
                if !newValue.isEmpty
                {
                    Task
                    {
                        await viewModel.performSearch(query: newValue)
                    }
                }
                if newValue.isEmpty
                {
                    viewModel.emptySearchUsers()
                }
            })
        }
    }
}

//MARK: - Search
extension AddGroupMembersScreen
{
    @ViewBuilder
    private func searchBar() -> some View
    {
        let field = HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.gray)
            TextField("Search users", text: $viewModel.searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isSearchFocused)
                .onSubmit { isSearchFocused = false }

            if !viewModel.searchText.isEmpty {
                Button {
                    viewModel.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.gray)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)

        Group {
            if #available(iOS 26.0, *) {
                field.glassEffect(.regular.tint(Color(ColorScheme.appBackgroundColor)).interactive(), in: .capsule)
            } else {
                field.background(Color(ColorScheme.appBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(ColorScheme.appBackgroundColor))
    }
}

//MARK: - List row
extension AddGroupMembersScreen
{
    private func rowView(for user: User) -> some View
    {
        UserView(userItem: user)
        {
            Spacer()
            let isUserSelected = viewModel.isUserSelected(user)
            createTrailingItem(withSelection: isUserSelected)
        }
    }
    
    private func createTrailingItem(withSelection isSelected: Bool) -> some View
    {
        let image = isSelected ? Image(systemName: "checkmark.circle.fill") : Image(systemName: "circle")
        let foregroundColor = isSelected ? Color.green : Color.gray
        return image
            .font(.system(size: 24))
            .foregroundStyle(foregroundColor)
    }
}

//MARK: - Toolbar items
extension AddGroupMembersScreen
{
    @ToolbarContentBuilder
    private func toolbarContent() -> some ToolbarContent
    {
        ToolbarItem(placement: .topBarLeading)
        {
            Button("Close", systemImage: "xmark") {
                dismiss()
            }
            .labelStyle(.iconOnly)
            .foregroundStyle(Color(ColorScheme.actionButtonsTintColor))
        }
        
        ToolbarItem(placement: .principal)
        {
            Text("Add members")
                .fontWeight(.bold)
                .foregroundStyle(.white)
        }
        
        ToolbarItem(placement: .topBarTrailing)
        {
            let foregroundColor = viewModel.disableAddButton ? Color.gray : Color(ColorScheme.actionButtonsTintColor)
            Button {
                isSearchFocused = false
                Task {
                    try? await viewModel.addSelectedUsers()
                    dismiss()
                }
            } label: {
                Image(systemName: "checkmark")
            }
            .foregroundStyle(foregroundColor)
            .disabled(viewModel.disableAddButton)
        }
    }
}

#Preview {
    AddGroupMembersScreen(chat: Chat(id: "preview", participants: [], recentMessageID: nil, name: "Preview group"))
}

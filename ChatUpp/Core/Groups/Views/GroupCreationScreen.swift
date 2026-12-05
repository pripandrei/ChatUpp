//
//  GroupCreationScreen.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 12/24/24.
//

import SwiftUI

struct GroupCreationScreen: View
{
    @StateObject private var groupCreationViewModel = GroupCreationViewModel()
    
//    @State private var searchText = ""
    @Environment(\.dismiss) private var dismiss
    
    var body: some View
    {
        NavigationStack(path: $groupCreationViewModel.navigationStack) {
            List {
                ForEach(NewChatOption.allCases) { item in
                    NewChatOptionHeaderView(item: item)
                        .onTapGesture {
                            groupCreationViewModel.isPrivateGroup = (item == .newPrivateGroup)
                            groupCreationViewModel.navigationStack.append(.addGroupMembers)
                        }
                        .listRowBackground(Color(ColorScheme.listCellBackgroundColor))
                }
                Section {
                    ForEach(groupCreationViewModel.allUsers) { member in
                        UserView(userItem: member)
                            .listRowBackground(Color(ColorScheme.listCellBackgroundColor))
                    }
                } header: {
                    Text("Users")
                        .font(.subheadline)
                        .bold()
                        .foregroundStyle(Color(ColorScheme.tabBarNormalItemsTintColor))
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(ColorScheme.appBackgroundColor))
//            .searchable(text: $searchText,
//                        placement: .navigationBarDrawer(displayMode: .always),
//                        prompt: "search for name")
            //            }
            .navigationTitle("New group")
            .navigationDestination(for: GroupCreationRoute.self, destination: { route in
                destinationRouteView(route)
            })
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                closeToolbarItem
            }
            .onAppear {
                Task {
                    try await Task.sleep(for: .seconds(0.5))
                    groupCreationViewModel.selectedGroupMembers.removeAll()
                }
            }
        }
    }
}

extension GroupCreationScreen
{
    @ViewBuilder
    private func destinationRouteView(_ route: GroupCreationRoute) -> some View
    {
        switch route {
        case .addGroupMembers:
            GroupMembersSelectionScreen(viewModel: groupCreationViewModel)
        case .setupGroupDetails:
            NewGroupSetupScreen(viewModel: groupCreationViewModel)
        }
    }
}


//MARK: Toolbar
extension GroupCreationScreen
{
    @ToolbarContentBuilder
    private var closeToolbarItem: some ToolbarContent
    {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarTrailing) {
                closeButton
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                closeButton
                    .buttonStyle(.plain)
                    .background(Color(ColorScheme.navigationItemsColor), in: Circle())
            }
        }
    }

    private var closeButton: some View
    {
        Button("Close", systemImage: "xmark") {
            dismiss()
        }
        .labelStyle(.iconOnly)
        .foregroundStyle(Color(ColorScheme.actionButtonsTintColor))
    }
}

// MARK: Sections
extension GroupCreationScreen
{
    // MARK: - Header section
    private struct NewChatOptionHeaderView: View
    {
        let item: NewChatOption
        
        var body: some View {
            Button {
                
            } label: {
                setupButtonLabel()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
        }
        
        private func setupButtonLabel() -> some View
        {
            HStack {
                Image(systemName: item.imageName)
                    .font(.system(size: 20))
                    .frame(width: 37, height: 37)
                    .foregroundStyle(Color(ColorScheme.actionButtonsTintColor))
                //                    .background(Color(.systemGray6))
                    .clipShape(.circle)
                    .padding(.trailing, 10)
                
                Text(item.title)
                    .foregroundStyle(Color(ColorScheme.actionButtonsTintColor))
                    .font(.system(size: 16))
            }
        }
    }
}

// MARK: Chat creation options
enum NewChatOption: String, CaseIterable, Identifiable
{
    case newPublicGroup = "New public group"
    case newPrivateGroup = "New private group"
    
    var id: String {
        return rawValue
    }
    
    var title: String {
        return rawValue
    }
    
    var imageName: String {
        switch self {
        case .newPublicGroup:
            return "person.2.fill"
        case .newPrivateGroup:
            return "lock.fill"
        }
    }
}



struct UserItem: Identifiable
{
    static let placeholder: Self = UserItem(name: "Placeholder", bio: "just chilling out")
    
    static var placeholders: [UserItem] =
    {
        let bios = ["I am thankful for support", "Have a nice life", "Get things done", "Smile some", "Lucky we", "can do this", "I am happy"]
        let names = ["kevin", "Adam", "Lilly", "Derik", "Faitha", "gabriel", "Barbara"]
        
        let userItems = (1..<17).map { number in
            UserItem(name: names.randomElement()!, bio: bios.randomElement()!)
        }
        
        return userItems
    }()
    
    let id: String
    let name: String
    var bio: String?
    var image: Data?
    
    init(id: String = UUID().uuidString, name: String, bio: String? = nil, image: Data? = nil)
    {
        self.id = id
        self.name = name
        self.bio = bio
        self.image = image
    }
    
}

//struct ContentView_Previews: PreviewProvider {
//    static var previews: some View {
//        GroupCreationScreen()
//    }
//}

#Preview {
    GroupCreationScreen()
    //    UserView()
}

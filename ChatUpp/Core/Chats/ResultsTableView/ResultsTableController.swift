//
//  ResultsTableController.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 11/8/23.
//

import UIKit
import SkeletonView

enum SkeletonAnimationState {
    case initiated
    case terminated
    case none
}

final class ResultsTableController: UITableViewController {
    
    enum SearchType {
        case local
        case global
    }
    
    weak var coordinatorDelegate: Coordinator?
    weak var tabBarVisibilityProtocol: TabBarVisibilityProtocol?
    
    var searchBar: UISearchBar?
    
    var shouldHideTabBar: Bool = false
    
    var filteredResults: [ResultsCellViewModel] = []
    var searchType: SearchType!
    private var noUserWasFoundLabel = UILabel()
    private var didPrintSkeletonGeometry = false
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        setupTableView()
        configureTextLabel()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Fixes cumulative upward content shift of the search results
        // after pushing/popping a view controller while search is active
        tableView.contentOffset.y = -tableView.adjustedContentInset.top
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if tableView.sk.isSkeletonActive {
            tableView.contentInset.top = view.safeAreaInsets.top
            tableView.contentOffset.y = -tableView.adjustedContentInset.top
            if !didPrintSkeletonGeometry {
                didPrintSkeletonGeometry = true
            }
        }
    }

    private func configureTextLabel() {
        tableView.addSubview(noUserWasFoundLabel)
        
        noUserWasFoundLabel.isHidden = true
        noUserWasFoundLabel.text = "No user's have been found"
        noUserWasFoundLabel.textColor = #colorLiteral(red: 0.547631681, green: 0.7303310037, blue: 0.989274919, alpha: 1)
        noUserWasFoundLabel.sizeToFit()
        
        noUserWasFoundLabel.translatesAutoresizingMaskIntoConstraints = false
        
        NSLayoutConstraint.activate([
            noUserWasFoundLabel.centerXAnchor.constraint(equalTo: tableView.centerXAnchor),
            noUserWasFoundLabel.centerYAnchor.constraint(equalTo: tableView.centerYAnchor, constant: -100),
        ])
    }
    
    func toggleSkeletonAnimation(_ value: SkeletonAnimationState) {
        if value == .initiated {
            SkeletonAnimationAppearance.initiateSkeletonAnimation(for: tableView)
            noUserWasFoundLabel.isHidden = true
        } else {
            SkeletonAnimationAppearance.terminateSkeletonAnimation(for: tableView)
            // Restore the inset that was applied manually during the skeleton
            tableView.contentInset.top = 0
            noUserWasFoundLabel.isHidden = false
        }
    }

    private func setupTableView() {
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(ResultsTableCell.self, forCellReuseIdentifier: ReuseIdentifire.SearchRusultsTableCell.searchResult.identifire)
        tableView.register(ResultsSectionHeaderView.self, forHeaderFooterViewReuseIdentifier: ResultsSectionHeaderView.reuseIdentifier)
        tableView.sectionHeaderTopPadding = 0
        tableView.rowHeight = 55
        tableView.backgroundColor = ColorScheme.appBackgroundColor
        tableView.isSkeletonable = true

        // Fixes the results list shifting further up after every
        // push/pop round-trip while the search controller is active
        extendedLayoutIncludesOpaqueBars = true
    }
}

//MARK: - SKELETON TABLE VIEW DATA SOURCE

extension ResultsTableController: SkeletonTableViewDataSource {
    func collectionSkeletonView(_ skeletonView: UITableView, cellIdentifierForRowAt indexPath: IndexPath) -> ReusableCellIdentifier {
       return ReuseIdentifire.SearchRusultsTableCell.searchResult.identifire
    }
}

//MARK: - TABLE VIEW DATASOURCE
extension ResultsTableController {

    override func numberOfSections(in tableView: UITableView) -> Int {
        if !filteredResults.isEmpty {
            return 1
        }
        return 0
    }
    
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return filteredResults.count
    }
    
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: ReuseIdentifire.SearchRusultsTableCell.searchResult.identifire,
                                                       for: indexPath) as? ResultsTableCell
        else {fatalError("Could not dequeue Results cell")}
        
        cell.configure(viewModel: filteredResults[indexPath.item])
        noUserWasFoundLabel.isHidden = true
        
        return cell
    }
}

//MARK: - TABLE VIEW DELEGATE
extension ResultsTableController
{
    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard !tableView.sk.isSkeletonActive else {return nil}
        guard let headerView = tableView.dequeueReusableHeaderFooterView(withIdentifier: ResultsSectionHeaderView.reuseIdentifier) as? ResultsSectionHeaderView
        else { return nil }
        
        headerView.setTitle(searchType == .local ? "Chats" : "Global search")
        
        return headerView
    }
    
    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        return 24
    }
    
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        
        searchBar?.resignFirstResponder()
        
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { _ in
            let result = self.filteredResults[indexPath.item]
            var conversationViewModel: ChatRoomViewModel!
        
            defer {
                self.coordinatorDelegate?.openConversationVC(conversationViewModel: conversationViewModel)
                self.shouldHideTabBar = true
            }

            if let existingChat = result.chat {
                conversationViewModel = ChatRoomViewModel(conversation: existingChat)
            } else if let user = result.participant,
                      let existingChat = self.findExisting1on1Chat(with: user.id) {
                conversationViewModel = ChatRoomViewModel(conversation: existingChat)
            } else {
                conversationViewModel = ChatRoomViewModel(participant: result.participant)
            }
        }
    }
    
    private func findExisting1on1Chat(with userID: String) -> Chat?
    {
        guard let authUserID = AuthenticationManager.shared.authenticatedUser?.uid else { return nil }
        
        let filter = NSPredicate(format: "ANY participants.userID == %@", authUserID)
        let chats = RealmDatabase.shared.retrieveObjects(ofType: Chat.self, filter: filter)?.toArray() ?? []
        
        return chats.first { !$0.isGroup && $0.participants.contains { $0.userID == userID } }
    }
}

//MARK: - Search bar delegate
extension ResultsTableController: UISearchBarDelegate
{
    func searchBarTextDidBeginEditing(_ searchBar: UISearchBar)
    {
        tabBarVisibilityProtocol?.hideTabBar()
    }

    func searchBarTextDidEndEditing(_ searchBar: UISearchBar) {
        if searchBar.text?.isEmpty == true {
            tabBarVisibilityProtocol?.showTabBar()
        }
    }
    
    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        tabBarVisibilityProtocol?.showTabBar()
    }
}

//MARK: - Section header
final class ResultsSectionHeaderView: UITableViewHeaderFooterView
{
    static let reuseIdentifier = "ResultsSectionHeaderView"
    
    private let titleLabel = UILabel()
    
    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        
        backgroundConfiguration = .clear()
        contentView.backgroundColor = ColorScheme.navigationBarBackgroundColor
        
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = UIFont(name: "HelveticaNeue", size: 13)!
        titleLabel.textColor = ColorScheme.textFieldPlaceholderColor
        contentView.addSubview(titleLabel)
        
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            titleLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
        ])
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func setTitle(_ title: String) {
        titleLabel.text = title.uppercased()
    }
}

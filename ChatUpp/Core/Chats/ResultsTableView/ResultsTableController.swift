//
//  ResultsTableController.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 11/8/23.
//

import UIKit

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
    /// while true the table serves skeleton placeholder rows (see
    /// SkeletonPlaceholderCell) instead of SkeletonView's table-level wrapper,
    /// which re-renders skeleton rows on app lifecycle passes
    private(set) var isShowingSkeletonPlaceholder = false
    private var noUserWasFoundLabel = UILabel()
    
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
        pruneInvalidResults()
    }
    
    /// Drops results backed by Realm objects that were deleted (e.g. the user
    /// left the group or removed the chat) while the results were displayed.
    @discardableResult
    func pruneInvalidResults() -> Bool {
        let validResults = filteredResults.filter { $0.chat?.isInvalidated != true }
        guard validResults.count != filteredResults.count else { return false }
        filteredResults = validResults
        tableView.reloadData()
        return true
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
        switch value {
        case .initiated:
            isShowingSkeletonPlaceholder = true
            noUserWasFoundLabel.isHidden = true
        case .terminated, .none:
            isShowingSkeletonPlaceholder = false
            noUserWasFoundLabel.isHidden = false
        }
        tableView.reloadData()
    }

    private func setupTableView() {
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(ResultsTableCell.self, forCellReuseIdentifier: ReuseIdentifire.SearchRusultsTableCell.searchResult.identifire)
        tableView.register(ResultsSectionHeaderView.self, forHeaderFooterViewReuseIdentifier: ResultsSectionHeaderView.reuseIdentifier)
        SkeletonPlaceholderCell.register(in: tableView)
        tableView.sectionHeaderTopPadding = 0
        tableView.rowHeight = 55
        tableView.backgroundColor = ColorScheme.appBackgroundColor

        // Fixes the results list shifting further up after every
        // push/pop round-trip while the search controller is active
        extendedLayoutIncludesOpaqueBars = true
    }
}

//MARK: - TABLE VIEW DATASOURCE
extension ResultsTableController {

    override func numberOfSections(in tableView: UITableView) -> Int {
        if isShowingSkeletonPlaceholder || !filteredResults.isEmpty {
            return 1
        }
        return 0
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if isShowingSkeletonPlaceholder {
            return SkeletonPlaceholderCell.rowCount(fillingHeightOf: tableView, rowHeight: tableView.rowHeight)
        }
        return filteredResults.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if isShowingSkeletonPlaceholder {
            return SkeletonPlaceholderCell.dequeue(from: tableView, for: indexPath, style: .compact)
        }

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
        guard !isShowingSkeletonPlaceholder else {return nil}
        guard let headerView = tableView.dequeueReusableHeaderFooterView(withIdentifier: ResultsSectionHeaderView.reuseIdentifier) as? ResultsSectionHeaderView
        else { return nil }
        
        headerView.setTitle(searchType == .local ? "Chats" : "Global search")
        
        return headerView
    }
    
    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        return isShowingSkeletonPlaceholder ? 0 : 24
    }
    
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        MessageBannerPresenter.shared.dismissBanner()

        searchBar?.resignFirstResponder()
        
        let result = filteredResults[indexPath.item]
        guard result.chat?.isInvalidated != true else {
            pruneInvalidResults()
            return
        }
        
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { _ in
            guard result.chat?.isInvalidated != true else {
                self.pruneInvalidResults()
                return
            }
            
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

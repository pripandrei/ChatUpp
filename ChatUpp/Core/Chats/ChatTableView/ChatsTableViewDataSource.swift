//
//  ChatsTableViewDataSource.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 10/6/23.
//

import UIKit
import SkeletonView

class ChatsTableViewDataSource: NSObject, UITableViewDataSource {

    let chatsViewModel: ChatsViewModel!

    init(viewModel: ChatsViewModel) {
        self.chatsViewModel = viewModel
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard !chatsViewModel.isCollectingInitialChats else {
            return SkeletonPlaceholderCell.rowCount(fillingHeightOf: tableView, rowHeight: tableView.rowHeight)
        }
        return chatsViewModel.cellViewModels.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard !chatsViewModel.isCollectingInitialChats else {
            return dequeueSkeletonCell(from: tableView, for: indexPath)
        }

        guard let cell = tableView.dequeueReusableCell(withIdentifier: ReuseIdentifire.ChatTableCell.chat.identifire, for: indexPath) as? ChatCell else {
            fatalError("Unable to dequeu reusable cell")
        }
        cell.configure(viewModel: chatsViewModel.cellViewModels[indexPath.row])

        return cell
    }

    private func dequeueSkeletonCell(from tableView: UITableView, for indexPath: IndexPath) -> UITableViewCell {
        return SkeletonPlaceholderCell.dequeue(from: tableView, for: indexPath, style: .regular)
    }
}

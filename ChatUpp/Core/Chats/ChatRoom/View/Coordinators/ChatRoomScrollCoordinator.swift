//
//  ChatRoomScrollCoordinator.swift
//  ChatUpp
//

import UIKit
import Foundation

/// Owns table scrolling: positioning at the newest message, insertion/removal
/// animation, content-inset anchoring and section-header pill visibility.
final class ChatRoomScrollCoordinator
{
    private let rootView: ChatRoomRootView
    private let viewModel: ChatRoomViewModel
    var dataSourceManager: ConversationDataSourceManager!

    var didFinishInitialScrollToUnseenIndexPathIfAny: Bool = false
    var isInitialHeightCascadeWindowActive: Bool = false
    var initialLandingIndexPath: IndexPath?
    var isScrollingToNewestMessage: Bool = false

    private var messageFlightDisplayLink: CADisplayLink?
    private var messageFlightStartOffsetY: CGFloat = 0
    private var messageFlightTargetOffsetY: CGFloat = 0
    private var messageFlightStartedAt: CFTimeInterval = 0
    private var messageFlightDuration: TimeInterval = 0

    init(rootView: ChatRoomRootView, viewModel: ChatRoomViewModel)
    {
        self.rootView = rootView
        self.viewModel = viewModel
    }

    var newestIndexPath: IndexPath? {
        let lastSection = rootView.tableView.numberOfSections - 1
        guard lastSection >= 0 else { return nil }
        let rows = rootView.tableView.numberOfRows(inSection: lastSection)
        guard rows > 0 else { return nil }
        return IndexPath(row: rows - 1, section: lastSection)
    }

    var isNewestCellFullyVisible: Bool {
        guard let newestIndexPath else { return true }
        return checkIfCellIsFullyVisible(at: newestIndexPath)
    }

    func isNewestIndexPathVisible() -> Bool {
        guard let newestIndexPath else { return false }
        return rootView.tableView.indexPathsForVisibleRows?.contains(newestIndexPath) ?? false
    }

    func scrollToCell(at indexPath: IndexPath)
    {
        guard indexPath.section < self.rootView.tableView.numberOfSections,
              indexPath.row < self.rootView.tableView.numberOfRows(inSection: indexPath.section)
        else { return }
        
        self.rootView.tableView.scrollToRow(at: indexPath, at: .top, animated: false)
        self.settleScroll(at: indexPath)
        self.initialLandingIndexPath = indexPath
        
    }

    func settleScroll(at indexPath: IndexPath)
    {
        let tableView = rootView.tableView
        
        var passes = 0
        while passes < 5
        {
            tableView.layoutIfNeeded()
            self.updateTopContentInsetToAnchorContentAtBottom()
            
            let minOffsetY = -tableView.adjustedContentInset.top
            let rowTopOffsetY = tableView.rectForRow(at: indexPath).minY - tableView.adjustedContentInset.top
            let targetOffsetY = max(minOffsetY, min(rowTopOffsetY, bottomOffsetY(for: tableView)))
            if abs(targetOffsetY - tableView.contentOffset.y) <= 0.5 { break }
            
            tableView.setContentOffset(CGPoint(x: tableView.contentOffset.x,
                                               y: targetOffsetY),
                                       animated: false)
            passes += 1
        }
        
        tableView.layoutIfNeeded()
    }

    func getCellVisibilityStatus(at indexPath: IndexPath) -> CellVisibilityStatus?
    {
        let table = rootView.tableView
        
        guard !table.visibleCells.isEmpty else {return nil}
        
        guard let cell = table.cellForRow(at: indexPath) else {
            return .offScreen
        }

        let cellRect = table.convert(cell.frame, to: rootView)
        let inputBarRect = rootView.inputBarContainer.frame

        let isCellVisible = cellRect.maxY <= inputBarRect.minY
        return isCellVisible ? .visible : .underInputBar
    }

    func checkIfCellIsFullyVisible(at indexPath: IndexPath) -> Bool
    {
        let table = rootView.tableView
        
        guard !table.visibleCells.isEmpty else {return true}
        
        guard let lastCell = table.cellForRow(at: indexPath) as? MessageCellSeenable else {
            return false
        }

        let lastCellRect = table.convert(lastCell.frame, to: rootView)
        let inputBarRect = rootView.inputBarContainer.frame

        return lastCellRect.maxY <= inputBarRect.minY
    }

    func toggleScrollBadgeButtonVisibility(shouldBeHidden: Bool)
    {
        guard rootView.scrollBadgeButton.isHidden != shouldBeHidden else {return}
        
        // See FootNote.swift - [40]
        UIView.transition(with: rootView.scrollBadgeButton,
                          duration: 0.3,
                          options: [.transitionCrossDissolve])
        {
            self.rootView.scrollBadgeButton.isHidden = shouldBeHidden
        }
    }

    func handleNewMessageDisplay() -> Bool
    {
        guard isNewestIndexPathVisible() || rootView.tableView.indexPathsForVisibleRows?.isEmpty == true else {
            return false
        }
        
        // See FootNote.swift - [3]
        guard didFinishInitialScrollToUnseenIndexPathIfAny else {
            scrollToNewestMessage(animated: false)
            return true
        }
        
        let isNewSectionAdded = viewModel.messageClusterRepository.messageClusters.last?.items.count == 1
        return animateNewestCellInsertion(withNewSectionAdded: isNewSectionAdded)
    }

    func animateNewestCellInsertion(withNewSectionAdded isNewSectionAdded: Bool) -> Bool
    {
        guard let indexPath = newestIndexPath else { return false }
        let tableView = rootView.tableView
        
        tableView.layoutIfNeeded()
        
        let visibleBottomY = tableView.contentOffset.y + tableView.bounds.height
            - tableView.adjustedContentInset.bottom
        guard let cell = tableView.cellForRow(at: indexPath) else {
            scheduleScrollToNewestFlight()
            return true
        }
        
        // See FootNote.swift - [30]
        let systemTopInset = tableView.adjustedContentInset.top - tableView.contentInset.top
        let availableHeight = tableView.bounds.height
            - tableView.adjustedContentInset.bottom
            - systemTopInset
        let isShortContent = tableView.contentSize.height <= availableHeight

        if !isShortContent, cell.frame.minY > visibleBottomY + 1
        {
            fadeInCellForFlight(cell, withNewSectionAdded: isNewSectionAdded, tableView: tableView)
            scheduleScrollToNewestFlight()
            return true
        }
        
        // See FootNote.swift - [30]
        
        var previousRowPositions: [IndexPath: CGFloat] = [:]
        for visibleIndexPath in tableView.indexPathsForVisibleRows ?? []
        {
            guard let visibleCell = tableView.cellForRow(at: visibleIndexPath) else { continue }
            previousRowPositions[visibleIndexPath] = visibleCell.frame.minY - tableView.contentOffset.y
        }

        var previousHeaderPositions: [Int: CGFloat] = [:]
        for section in Set(previousRowPositions.keys.map(\.section)).sorted()
        {
            if isNewSectionAdded, section == tableView.numberOfSections - 1 { continue }
            guard let headerView = tableView.headerView(forSection: section) else { continue }
            previousHeaderPositions[section] = headerView.frame.minY - tableView.contentOffset.y
        }

        updateTopContentInsetToAnchorContentAtBottom()
        tableView.contentOffset = CGPoint(x: tableView.contentOffset.x,
                                          y: bottomOffsetY(for: tableView))
        tableView.layoutIfNeeded()

        let cellTopInView = tableView.convert(cell.frame, to: rootView).minY
        let slideDistance = max(60, rootView.inputBarContainer.frame.minY - cellTopInView)

        cell.transform = CGAffineTransform(translationX: 0, y: slideDistance)
        cell.alpha = 0

        var newSectionHeaderView: UITableViewHeaderFooterView?
        if isNewSectionAdded,
           let headerView = tableView.headerView(forSection: tableView.numberOfSections - 1) {
            newSectionHeaderView = headerView
            // See FootNote.swift - [30]
            headerView.transform = CGAffineTransform(scaleX: 0.1, y: 0.1)
                .concatenating(CGAffineTransform(translationX: 0, y: slideDistance))
            // See FootNote.swift - [30]
            (headerView as? SectionDateHeaderView)?.setDatePillVisible(false, animated: false)
        }

        var glidingCells: [UITableViewCell] = []
        for (previousIndexPath, previousVisualY) in previousRowPositions
            where previousIndexPath != indexPath
        {
            guard let previousCell = tableView.cellForRow(at: previousIndexPath) else { continue }
            let shift = previousVisualY - (previousCell.frame.minY - tableView.contentOffset.y)
            if abs(shift) > 0.5
            {
                previousCell.transform = CGAffineTransform(translationX: 0, y: shift)
                glidingCells.append(previousCell)
            }
        }

        var glidingHeaders: [UITableViewHeaderFooterView] = []
        for (section, previousVisualY) in previousHeaderPositions
        {
            guard let headerView = tableView.headerView(forSection: section) else { continue }
            let shift = previousVisualY - (headerView.frame.minY - tableView.contentOffset.y)
            if abs(shift) > 0.5
            {
                headerView.transform = CGAffineTransform(translationX: 0, y: shift)
                glidingHeaders.append(headerView)
            }
        }

        UIView.animate(withDuration: 0.3,
                       delay: 0.1,
                       options: [.beginFromCurrentState])
        {
            cell.transform = .identity
            cell.alpha = 1
            glidingCells.forEach { $0.transform = .identity }
            glidingHeaders.forEach { $0.transform = .identity }

            newSectionHeaderView?.transform = .identity
            (newSectionHeaderView as? SectionDateHeaderView)?.setDatePillVisible(true, animated: true)
        } completion: { _ in
            self.settleScrollAtNewestMessage()
        }
        
        return true
    }

    func fadeInCellForFlight(_ cell: UITableViewCell,
                                     withNewSectionAdded isNewSectionAdded: Bool,
                                     tableView: UITableView)
    {
        cell.alpha = 0

        var headerView: SectionDateHeaderView?
        if isNewSectionAdded,
           let realizedHeader = tableView.headerView(forSection: tableView.numberOfSections - 1) as? SectionDateHeaderView
        {
            headerView = realizedHeader
            realizedHeader.setDatePillVisible(false, animated: false)
        }

        UIView.animate(withDuration: 0.3,
                       delay: 0.1,
                       options: [.beginFromCurrentState])
        {
            cell.alpha = 1
            headerView?.setDatePillVisible(true, animated: true)
        }
    }

    func scheduleScrollToNewestFlight()
    {
        let flightDelay = rootView.inputBarHeader != nil ? 0.35 : 0.1
        executeAfter(seconds: flightDelay) {
            self.scrollToNewestMessage(animated: true)
        }
    }

    func handleMessagesRemoval()
    {
        let tableView = rootView.tableView
        tableView.layoutIfNeeded()
        
        let previousOffsetY = tableView.contentOffset.y
        let previousContentHeight = tableView.contentSize.height
        let wasAnchoredAtBottom = abs(previousOffsetY - bottomOffsetY(for: tableView)) <= 0.5
        
        var visibleCellPositions: [MessageCellViewModel: CGFloat] = [:]
        for indexPath in tableView.indexPathsForVisibleRows ?? []
        {
            if let item = dataSourceManager.itemIdentifier(at: indexPath),
               let cell = tableView.cellForRow(at: indexPath)
            {
                visibleCellPositions[item] = cell.frame.minY - tableView.contentOffset.y
            }
        }
        
        var headerPositions: [Date: CGFloat] = [:]
        for section in 0..<tableView.numberOfSections
        {
            if let header = tableView.headerView(forSection: section),
               let date = dataSourceManager.sectionDate(at: section)
            {
                headerPositions[date] = header.frame.minY - tableView.contentOffset.y
            }
        }
        
        dataSourceManager.configureSnapshot(animationType: .none)
        
        tableView.layoutIfNeeded()
        
        updateTopContentInsetToAnchorContentAtBottom()
        if wasAnchoredAtBottom
        {
            var passes = 0
            while passes < 5
            {
                tableView.layoutIfNeeded()
                self.updateTopContentInsetToAnchorContentAtBottom()
                let targetOffsetY = bottomOffsetY(for: tableView)
                if abs(targetOffsetY - tableView.contentOffset.y) <= 0.5 { break }
                tableView.contentOffset.y = targetOffsetY
                passes += 1
            }
            tableView.layoutIfNeeded()
        } else {
            let targetOffsetY = previousOffsetY + (tableView.contentSize.height - previousContentHeight)
            tableView.contentOffset.y = max(targetOffsetY, -tableView.adjustedContentInset.top)
            tableView.layoutIfNeeded()
        }
        
        // See FootNote.swift - [3]
        guard didFinishInitialScrollToUnseenIndexPathIfAny else { return }
        
        var glidingViews: [(view: UIView, shift: CGFloat)] = []
        for (item, oldVisualY) in visibleCellPositions
        {
            guard let newIndexPath = dataSourceManager.indexPath(for: item),
                  let cell = tableView.cellForRow(at: newIndexPath) else { continue }
            
            let shift = oldVisualY - (cell.frame.minY - tableView.contentOffset.y)
            if abs(shift) > 0.5 { glidingViews.append((cell, shift)) }
        }
        for (date, oldVisualY) in headerPositions
        {
            guard let section = dataSourceManager.sectionIndex(for: date),
                  let header = tableView.headerView(forSection: section) else { continue }
            
            let shift = oldVisualY - (header.frame.minY - tableView.contentOffset.y)
            if abs(shift) > 0.5 { glidingViews.append((header, shift)) }
        }
        
        for glidingView in glidingViews
        {
            glidingView.view.transform = CGAffineTransform(translationX: 0, y: glidingView.shift)
            UIView.animate(withDuration: 0.3,
                           delay: 0,
                           options: [.curveEaseOut, .allowUserInteraction])
            {
                glidingView.view.transform = .identity
            }
        }
    }

    func scrollToBottom(animated: Bool = true, delayed: Bool = true)
    {
        if delayed
        {
            executeAfter(seconds: 0.2) {
                self.scrollToNewestMessage(animated: animated)
            }
        } else {
            scrollToNewestMessage(animated: animated)
        }
    }

    func scrollToNewestMessage(animated: Bool, flightDuration: TimeInterval? = nil)
    {
        let tableView = rootView.tableView
        tableView.layoutIfNeeded()
        
        if animated
        {
            // See FootNote.swift - [42]
            isScrollingToNewestMessage = true
            
            if let flightDuration
            {
                // See FootNote.swift - [43]
                startAnimatedFlightToNewestMessage(duration: flightDuration)
                return
            }
            
            tableView.setContentOffset(CGPoint(x: tableView.contentOffset.x,
                                               y: bottomOffsetY(for: tableView)),
                                       animated: true)
            return
        }
        
        tableView.setContentOffset(CGPoint(x: tableView.contentOffset.x,
                                           y: bottomOffsetY(for: tableView)),
                                   animated: false)
        settleScrollAtNewestMessage()
    }

    func startAnimatedFlightToNewestMessage(duration: TimeInterval)
    {
        let tableView = rootView.tableView

        messageFlightStartOffsetY  = tableView.contentOffset.y
        messageFlightTargetOffsetY = bottomOffsetY(for: tableView)
        messageFlightStartedAt     = CACurrentMediaTime()
        messageFlightDuration      = duration

        isScrollingToNewestMessage = true

        messageFlightDisplayLink?.invalidate()
        let displayLink = CADisplayLink(target: self,
                                        selector: #selector(updateMessageFlight))
        displayLink.add(to: .main, forMode: .common)
        messageFlightDisplayLink = displayLink
    }

    @objc func updateMessageFlight()
    {
        guard isScrollingToNewestMessage else
        {
            messageFlightDisplayLink?.invalidate()
            messageFlightDisplayLink = nil
            return
        }

        let progress = min((CACurrentMediaTime() - messageFlightStartedAt) / messageFlightDuration, 1)
        let eased = progress * progress * (3 - 2 * progress)

        rootView.tableView.contentOffset.y = messageFlightStartOffsetY
            + (messageFlightTargetOffsetY - messageFlightStartOffsetY) * eased

        if progress >= 1
        {
            messageFlightDisplayLink?.invalidate()
            messageFlightDisplayLink = nil
            isScrollingToNewestMessage = false
            settleScrollAtNewestMessage()
        }
    }

    func settleScrollAtNewestMessage()
    {
        let tableView = rootView.tableView
        
        var passes = 0
        while passes < 5
        {
            tableView.layoutIfNeeded()
            self.updateTopContentInsetToAnchorContentAtBottom()
            let targetOffsetY = bottomOffsetY(for: tableView)
            if abs(targetOffsetY - tableView.contentOffset.y) <= 0.5 { break }
            
            tableView.setContentOffset(CGPoint(x: tableView.contentOffset.x,
                                               y: targetOffsetY),
                                       animated: false)
            passes += 1
        }
        
        tableView.layoutIfNeeded()
    }

    func bottomOffsetY(for tableView: UITableView) -> CGFloat
    {
        let minOffsetY = -tableView.adjustedContentInset.top
        return max(minOffsetY,
                   tableView.contentSize.height - tableView.bounds.height + tableView.adjustedContentInset.bottom)
    }

    func updateTopContentInsetToAnchorContentAtBottom()
    {
        let tableView = rootView.tableView

        if dataSourceManager.isSkeletonDisplayed
        {
            let systemTopInset = tableView.adjustedContentInset.top - tableView.contentInset.top
            let collapsedInset = -systemTopInset

            if tableView.contentInset.top != collapsedInset
            {
                tableView.contentInset.top = collapsedInset
                tableView.contentOffset.y = -tableView.adjustedContentInset.top
            }
            return
        }

        let systemTopInset = tableView.adjustedContentInset.top - tableView.contentInset.top
        let availableHeight = tableView.bounds.height
            - tableView.adjustedContentInset.bottom
            - systemTopInset
        let contentHeight = tableView.contentSize.height

            let flexibleInset = max(0, availableHeight - contentHeight)

            if tableView.contentInset.top != flexibleInset
            {
                tableView.contentInset.top = flexibleInset
            }
    }

    func handleRowAndSectionInsertion(with indexPath: IndexPath,
                                              withAnimation: Bool)
    {
        // See FootNote.swift - [5]
        if withAnimation {
            UIView.animate(withDuration: 0.0) {
                if self.viewModel.messageClusterRepository.messageClusters.count > self.rootView.tableView.numberOfSections
                {
                    self.rootView.tableView.insertSections(IndexSet(integer: 0), with: .none)
                } else {
                    self.rootView.tableView.insertRows(at: [indexPath], with: .automatic)
                }
            }
        } else {
            // See FootNote.swift - [1]
            UIView.performWithoutAnimation {
                if self.viewModel.messageClusterRepository.messageClusters.count > self.rootView.tableView.numberOfSections
                {
                    self.rootView.tableView.insertSections(IndexSet(integer: 0), with: .none)
                } else {
                    self.rootView.tableView.insertRows(at: [indexPath], with: .automatic)
                }
            }
        }
    }

    func findNewestVisibleIndexPath() -> IndexPath?
    {
        if let visibleIndices = rootView.tableView.indexPathsForVisibleRows?.sorted(),
           let lastVisible = visibleIndices.last(where: { checkIfCellIsFullyVisible(at: $0) })
        {
            return lastVisible
        }
        return nil
    }

    func reconcileSectionHeaderVisibilityAfterOffsetShift(animated: Bool)
    {
        let tableView = rootView.tableView
        let isScrollActive = tableView.isTracking || tableView.isDragging || tableView.isDecelerating
        toggleSectionHeaderVisibility(isScrollActive: isScrollActive, withAnimation: animated)
    }

    func toggleSectionHeaderVisibility(isScrollActive: Bool, withAnimation: Bool = true)
    {
        let tableView = rootView.tableView
        
        guard let visibleIndices = tableView.indexPathsForVisibleRows
        else { return }
        
        // See FootNote.swift - [30]
        let viewportTopY = tableView.contentOffset.y + tableView.adjustedContentInset.top
        
        for section in Set(visibleIndices.map(\.section))
        {
            guard let headerView = tableView.headerView(forSection: section)
            else { continue }
            
            let isOverlayPinnedHeader = tableView.rectForHeader(inSection: section).minY < viewportTopY - 0.5
            let isPillVisible = isScrollActive || !isOverlayPinnedHeader
            
            (headerView as? SectionDateHeaderView)?.setDatePillVisible(isPillVisible,
                                                                       animated: withAnimation)
        }
    }
}

enum CellVisibilityStatus
{
    case visible
    case underInputBar
    case offScreen
}

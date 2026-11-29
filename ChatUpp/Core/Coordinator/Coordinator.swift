//
//  Coordinator.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 10/8/23.
//

import Foundation
import UIKit
import SwiftUI
import Combine

protocol Coordinator: AnyObject
{
    func start()
    func presentLogInForm()
    func handleSignOut()
    func pushSignUpVC()
    func pushPhoneSingInVC()
    func pushUsernameRegistration()
    func dismissNaviagtionController()
    func pushMailSignInController(viewModel: LoginViewModel)
    func openConversationVC(conversationViewModel: ChatRoomViewModel)
    func pushPhoneCodeVerificationViewController(phoneViewModel: PhoneSignInViewModel)
    func showProfileDeletionVC(viewModel: ProfileDeletionViewModel)
    
    func pushProfileEditingVC(viewModel:ProfileEditingViewModel)
    func dismissEditProfileVC()
    func showGroupCreationScreen()
    func showChatRoomInformationScreen(viewModel: ChatRoomInformationViewModel)
    func openThemeScreen()
    func showNicknameUpdateScreen(_ nickname: String, updateCompletion: @escaping (String) -> Void)
}

class MainCoordinator: Coordinator, SwiftUI.ObservableObject
{
    private var tabBar: TabBarViewController
    private var loginNavigationController: UINavigationController!
    
    
    init(tabBar: TabBarViewController) {
        self.tabBar = tabBar
    }
    
    private func setupTabBarItems()
    {
        tabBar.setupTabBarController()
        tabBar.chatsViewController?.coordinatorDelegate = self
        tabBar.settingsViewController?.coordinatorDelegate = self
    }
    
    func start() {
        do {
            try AuthenticationManager.shared.getAuthenticatedUser()
            setupTabBarItems()
        } catch {
            presentLogInForm()
        }
    }
    
    func pushSignUpVC() {
        let signUpVC = EmailSignUpViewController()
        signUpVC.coordinator = self
        loginNavigationController.pushViewController(signUpVC, animated: true)
    }
    
    func pushPhoneSingInVC() {
        let phoneSignInVC = PhoneSignInViewController()
        phoneSignInVC.coordinator = self
        loginNavigationController.pushViewController(phoneSignInVC, animated: true)
    }
    
    func presentLogInForm()
    {
        let loginVC = LoginViewController()
        loginVC.coordinatorDelegate = self
        
        loginNavigationController = UINavigationController(rootViewController: loginVC)
        
        loginNavigationController.modalTransitionStyle = .coverVertical
        loginNavigationController.modalPresentationStyle = .fullScreen
        tabBar.present(loginNavigationController, animated: true)
    }
    
    func pushUsernameRegistration() {
        let usernameRegistrationVC = UsernameRegistrationViewController()
        usernameRegistrationVC.coordinator = self
        loginNavigationController.pushViewController(usernameRegistrationVC, animated: true)
    }
    
    func handleSignOut()
    {
//        self.resetWindowRoot()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            tabBar.destroyItems()
        }
        presentLogInForm()
    }
    
    private func resetWindowRoot()
    {
        self.tabBar = TabBarViewController()
        Utilities.windowRoot = tabBar
    }

    func openConversationVC(conversationViewModel: ChatRoomViewModel)
    {
        let conversationVC = ChatRoomViewController(conversationViewModel: conversationViewModel)
        conversationVC.coordinatorDelegate = self
        
        // Push on the outer navigation controller (the one containing the
        // tab bar) so the chat room slides in over the full window while
        // the tab bar keeps its items and is simply covered underneath.
        if let outerNavController = tabBar.navigationController
        {
            outerNavController.pushViewController(conversationVC, animated: true)
        } else {
            tabBar.chatsNavigationController?.pushViewController(conversationVC, animated: true)
        }
    }
    
    func pushPhoneCodeVerificationViewController(phoneViewModel: PhoneSignInViewModel)
    {
        let phoneCodeVerificationVC = PhoneCodeVerificationViewController(viewModel: phoneViewModel)
        phoneCodeVerificationVC.coordinator = self
        loginNavigationController.pushViewController(phoneCodeVerificationVC, animated: true)
    }
    
    
    func dismissNaviagtionController()
    {
        setupTabBarItems()
        loginNavigationController.dismiss(animated: true)
        loginNavigationController = nil
//        tabBar.selectedIndex = 0
    }
    
    func pushMailSignInController(viewModel: LoginViewModel) {
        let mailVC = MailSignInViewController(viewModel: viewModel)
        loginNavigationController.pushViewController(mailVC, animated: true)
    }
    
    func pushProfileEditingVC(viewModel: ProfileEditingViewModel)
    {
        let profileEditingVC = ProfileEditingViewController(viewModel: viewModel)
        profileEditingVC.coordinatorDelegate = self
        
        let navController = UINavigationController(rootViewController: profileEditingVC)
        navController.modalPresentationStyle = .fullScreen
        navController.modalTransitionStyle = .crossDissolve
        
        tabBar.settingsNavigationController?.present(navController, animated: true)
    }
    
    func dismissEditProfileVC() {
        tabBar.settingsNavigationController?.dismiss(animated: true)
    }
    
    func showProfileDeletionVC(viewModel: ProfileDeletionViewModel)
    {
        let profileDeletionVC = ProfileDeletionViewController(viewModel: viewModel)
        
        profileDeletionVC.coordinatorDelegate = self
        profileDeletionVC.modalPresentationStyle = .pageSheet
        profileDeletionVC.modalTransitionStyle = .coverVertical
        tabBar.settingsNavigationController?.present(profileDeletionVC, animated: true)
    }
    
    func showGroupCreationScreen()
    {
        let groupCreationScreen = GroupCreationScreen().environmentObject(self)
        let hostingController = UIHostingController(rootView: groupCreationScreen)
        hostingController.modalPresentationStyle = .pageSheet
        hostingController.modalTransitionStyle = .coverVertical
        tabBar.present(hostingController, animated: true)
    }
    
    func showChatRoomInformationScreen(viewModel: ChatRoomInformationViewModel)
    {
        let chatRoomInfoScreen = ChatRoomInformationScreen(viewModel: viewModel)
        let hostingController = UIHostingController(rootView: chatRoomInfoScreen)
        hostingController.view.backgroundColor = .clear
        NavigationBarAppearance.configureTransparentNavigationBarAppearance(for: hostingController)

        // Opened from inside a chat room, which lives on the outer stack
        // above the tab bar - push there so it stacks on top of the room.
        (tabBar.navigationController ?? tabBar.chatsNavigationController)?.pushViewController(hostingController, animated: true)
    }
    
    func openThemeScreen()
    {
        let themePackScreen = ThemesPackScreen()
        let hostingController = UIHostingController(rootView: themePackScreen)
        hostingController.title = "Chat wallpaper"
        hostingController.view.backgroundColor = .clear
        hostingController.hidesBottomBarWhenPushed = true

        // The settings stack's bar is hidden while Settings is on top;
        // the theme screen needs it visible.
        tabBar.settingsNavigationController?.setNavigationBarHidden(false, animated: false)
        tabBar.settingsNavigationController?.pushViewController(hostingController, animated: true)
    }
    
    func showNicknameUpdateScreen(_ userNickname: String,
                                  updateCompletion: @escaping (String) -> Void)
    {
        let nicknameUpdateScreen = NicknameUpdateScreen(nickname: userNickname, onUpdate: updateCompletion)
        let hostingVC = UIHostingController(rootView: nicknameUpdateScreen)
        hostingVC.view.backgroundColor = .clear
        
        hostingVC.modalPresentationStyle = .pageSheet
        hostingVC.modalTransitionStyle = .coverVertical

        tabBar.settingsNavigationController?.visibleViewController?.present(hostingVC, animated: true)
    }
}

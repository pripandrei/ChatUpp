//
//  UserManagerRealtimeDB.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 7/8/24.
//

/// IMPORTANT: Firebase functions were implemented in order to listen for changes inside Realtime database
//  and update/mirror them to Firestore database,
//  so updating "is_active" and "last_seen" fields of user will only be made inside Realtime DB,
//  and after that, Firebase functions will take care of mirroring update to Firestore DB
//  You can find them inside ChatUpp/functions/index.js

/// UPDATE!: Firebase functions are currently disabled (Firebase plan was modified to Spark Plan)
/// Aditional functionallity was implemented inside project to cover all Firebase functions functionality
/// Firebase functions will be automatically enabled when plan will be updated to Blaze Plan

// TODO: Things to remove after transitioning back to listening for is_active and "last_seen" fields from Firebase DB:
/// - DBUser.updateActiveStatus
/// - UserManagerRealtimeDB.shared.addObserverToUsers everywhere in code
/// - DBUser.isActive change from optional

import Foundation
import FirebaseCore
import FirebaseDatabase
import Combine

//typealias RealtimeDBObserver = DatabaseReference

protocol RealtimeObservable {
    func removeAllObservers()
}

extension DatabaseReference: RealtimeObservable {}

final class RealtimeUserService: AuthUserProtocol
{
    private init()
    {
        guard let databaseURL = FirebaseApp.app()?.options.databaseURL else {
            fatalError("DATABASE_URL missing from Firebase configuration")
        }
        self.database = Database.database(url: databaseURL)
        self.usersReference = database.reference(withPath: "users")

        NetworkMonitor.shared.$isReachable
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isReachable in
                isReachable ? self?.goOnline() : self?.goOffline()
            }
            .store(in: &cancellables)
    }

    static let shared = RealtimeUserService()
    private let database: Database
    private let usersReference: DatabaseReference
    private var onDisconnectRefListener: DatabaseReference?
    private var cancellables: Set<AnyCancellable> = []

    /// - re-establish presence after connectivity is restored:
    /// the onDisconnect handler is one-shot, so it must be re-registered on every reconnect
    private func goOnline()
    {
        database.goOnline()
        updateUserActiveStatus(isActive: true)
        Task { [weak self] in
            try? await self?.cancelOnDisconnect()
            try? await self?.setupOnDisconnect()
        }
    }

    /// - intentionally drop the connection so the server fires onDisconnect immediately
    private func goOffline()
    {
        database.goOffline()
    }
    
    /// - create user
    func createUser(user: User) {
        let userData: [String: Any?] = [
            "user_id": user.id,
            "is_active": user.isActive,
            "last_seen": user.lastSeen!.timeIntervalSince1970
        ]
            usersReference.child(user.id).setValue(userData)
    }
    
    /// - update active status
    func updateUserActiveStatus(isActive: Bool)
    {
        guard let authUserID = authUser?.uid else {return}
        let userData: [String: Any] = [
            "is_active": isActive
        ]
        usersReference.child(authUserID).updateChildValues(userData)
    }
    
    /// - user on disconnect setup
    func setupOnDisconnect() async throws
    {
        let userData: [String: Any] = [
            "is_active": false,
            "last_seen": ServerValue.timestamp()
        ]
        do {
            guard let authUserID = authUser?.uid else {return}
            self.onDisconnectRefListener = try await usersReference.child(authUserID).onDisconnectUpdateChildValues(userData)
        } catch {
            print(error.localizedDescription)
        }
    }
    
    func cancelOnDisconnect() async throws
    {
        try await onDisconnectRefListener?.cancelDisconnectOperations()
    }
    
    func addObserverToUsers(_ userID: String) -> AnyPublisher<User, Never>
    {
        let subject = PassthroughSubject<User, Never>()
        let userRef = usersReference.child(userID)

        let handle = userRef.observe(.value) { snapshot in
            do {
                let user = try snapshot.data(as: User.self)
                subject.send(user)
            } catch {
                print("Could not decode Realtime DBUser: ", error.localizedDescription)
            }
        }
        return subject
            .handleEvents(receiveCancel: {
                userRef.removeObserver(withHandle: handle)
            })
            .eraseToAnyPublisher()
    }
}

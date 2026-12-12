//
//  ChatRoomMessageComposer.swift
//  ChatUpp
//

import UIKit
import Photos
import PhotosUI

    func triggerHapticFeedback(style: UIImpactFeedbackGenerator.FeedbackStyle)
    {
        let haptic = UIImpactFeedbackGenerator(style: style)
        haptic.prepare()
        haptic.impactOccurred()
    }

/// Owns composing and sending messages (text, image, audio, sticker, edit)
/// plus the image-source pickers that feed the composer.
final class ChatRoomMessageComposer: NSObject
{
    private let rootView: ChatRoomRootView
    private let viewModel: ChatRoomViewModel
    private let inputMessageTextViewDelegate: InputBarTextViewDelegate
    var dataSourceManager: ConversationDataSourceManager!
    var scrollCoordinator: ChatRoomScrollCoordinator!
    var layoutCoordinator: ChatRoomLayoutCoordinator!
    var gestureHandler: ChatRoomGestureHandler!
    weak var presentingViewController: UIViewController?

    private var messageImage: UIImage? = nil
    private let alertPresenter: AlertPresenter = .init()

    init(rootView: ChatRoomRootView, viewModel: ChatRoomViewModel, inputMessageTextViewDelegate: InputBarTextViewDelegate)
    {
        self.rootView = rootView
        self.viewModel = viewModel
        self.inputMessageTextViewDelegate = inputMessageTextViewDelegate
    }

    func updateRecordingTime(_ time: TimeInterval)
    {
        let minutes = Int(time) / 60
        let seconds = Int(time) % 60
        let milliseconds = (Int((time - floor(time)) * 1000)) / 10

        let timeString = String(format: "%2d:%02d.%02d", minutes, seconds, milliseconds)
        rootView.updateRecCounterLabelText(with: timeString)
    }

    func handleRecordingCancellation()
    {
        rootView.destroyVoiceRecUIComponents()
        AudioSessionManager.shared.stopRecording(withAudioRecDeletion: true)
        print("cancelled rec publisher")
    }

    func terminateAudioSession()
    {
        let audioManager = AudioSessionManager.shared
        
        if audioManager.isRecording()
        {
            audioManager.recordCancellationSubject.send(())
        }
        if audioManager.isAudioPlaying
        {
            audioManager.stopPlayback()
        }
    }

    @objc func beginVoiceRecording()
    {
        triggerHapticFeedback(style: .medium)
        
        executeAfter(seconds: 0.1) // See FootNote.swift - [64]
        {
            PermissionManager.shared.requestMicrophonePermission { granted in
                Task { @MainActor in
                    if granted {
                        self.rootView.setupVoiceRecUIComponents()
                        AudioSessionManager.shared.pause()
                        AudioSessionManager.shared.startRecording()
                    } else
                    {
                        self.alertPresenter.presentPermissionDeniedAlert(from: self.presentingViewController!, for: .microphone)
                    }
                }
            }
        }
    }

    @objc func joinGroupBtnWasTapped()
    {
        UIView.animate(withDuration: 0.4)
        {
            self.rootView.joinChatRoomButton.layer.opacity = 0.0
        } completion: { _ in
            self.rootView.joinChatRoomButton.isHidden = true
            self.rootView.joinActivityIndicator.startAnimating() 
            
            Task { @MainActor in
                try await Task.sleep(for: .seconds(1))
                try await self.viewModel.joinGroup()
                
                self.rootView.joinActivityIndicator.stopAnimating()
                self.rootView.setInputBarParametersVisibility(shouldHideJoinButton: true, shouldAnimate: true)
            }
        }
    }

    @objc func editMessageBtnWasTapped() {
        guard let editedMessage = rootView.messageTextView.text else {return}
        viewModel.shouldEditMessage?(editedMessage) 
        rootView.sendEditMessageButton.isHidden = true
        rootView.messageTextView.text.removeAll()
        layoutCoordinator.animateInputBarHeaderViewDestruction()
    }

    func determineMessageType(text: String, image: UIImage?) -> MessageType?
    {
        switch (text.isEmpty, image) {
        case (false, .some): return .imageText
        case (false, .none): return .text
        case (true, .some): return .image
        case (true, .none): return nil
        }
    }

    func clearTextViewInput()
    {
        removeTextViewText()
        inputMessageTextViewDelegate.invalidateTextViewSize(immediately: true)
        callTextViewDidChange()
    }

    @MainActor @objc func sendMessageButtonWasTapped()
    {
        if AudioSessionManager.shared.isRecording() {
            handleAudioMessageSend()
        } else {
            handleComposedMessageSend()
        }
    }

    @MainActor func handleAudioMessageSend()
    {
        rootView.destroyVoiceRecUIComponents()
        
        guard let url = AudioSessionManager.shared.getRecordedAudioURL() else {
            AudioSessionManager.shared.stopRecording()
            return
        }
        
        AudioSessionManager.shared.stopRecording()
        
        Task {
            let samples = await viewModel.generateWaveform(from: url)
            viewModel.createVoiceMessage(fromURL: url, withAudioSamples: samples)
            updateUIOnNewMessageCreation(.audio)
        }
    }

    @MainActor func handleComposedMessageSend()
    {
        let trimmedText = getTrimmedString()
        let image = messageImage
        messageImage = nil
        
        guard let messageType = determineMessageType(text: trimmedText, image: image) else {
            return
        }
        
        viewModel.ensureConversationExists()
        
        let imageSampleRepo = image.map { ImageSampleRepository(image: $0, type: .message) }
        let media = imageSampleRepo.map { MessageMediaContent.image(path: $0.imagePath(for: .original)) }
        
        let message = viewModel.createMessageLocally(
            ofType: messageType,
            text: trimmedText,
            media: media
        ) 
        
        Task { @MainActor in
            if let repo = imageSampleRepo
            {
                await viewModel.saveImagesLocally(fromImageRepository: repo, for: message.id)
            }
            updateUIOnNewMessageCreation(messageType)
        }
        
        viewModel.syncMessageWithFirestore(message.freeze(), imageRepository: imageSampleRepo)
    }

    func createStickerMessage(_ path: String)
    {
        Task { @MainActor in
            self.viewModel.ensureConversationExists()

            let media = MessageMediaContent.sticker(path: path)
            let message = self.viewModel.createMessageLocally(ofType: .sticker,
                                                              text: nil,
                                                              media: media)
            self.updateUIOnNewMessageCreation(.sticker)
            self.viewModel.syncMessageWithFirestore(message.freeze(), imageRepository: nil)
        }
    }

    func updateUIOnNewMessageCreation(_ messageType: MessageType)
    {
        var wasInputBarExpanded = false
        
        switch messageType
        {
        case .text, .imageText:
            wasInputBarExpanded = inputMessageTextViewDelegate.messageTextViewNumberOfLines > 1
            if wasInputBarExpanded
            {
                let previousLineCount = inputMessageTextViewDelegate.messageTextViewNumberOfLines
                inputMessageTextViewDelegate.updateLinesNumber(1)
                
                if rootView.greetingView != nil
                {
                    rootView.updateGreetingLineLift(layoutCoordinator.greetingLineLift)
                }
                
                // See FootNote.swift - [45]
                let tableView = rootView.tableView
                let lineDelta = CGFloat(1 - previousLineCount)
                let previousOffsetY = tableView.contentOffset.y
                
                UIView.animate(withDuration: 0.15)
                {
                    let collapsedInset = tableView.contentInset.bottom + (self.rootView.messageTextView.font!.lineHeight * lineDelta)
                    tableView.contentInset.bottom = collapsedInset
                    tableView.verticalScrollIndicatorInsets.bottom = collapsedInset
                    tableView.contentOffset = CGPoint(x: tableView.contentOffset.x, y: previousOffsetY)
                }
            }
            clearTextViewInput()
        default: break
        }
        layoutCoordinator.closeInputBarHeaderView()
        
        if wasInputBarExpanded
        {
            // See FootNote.swift - [46]
            executeAfter(seconds: 0.15)
            {
                // See FootNote.swift - [16]
                self.dataSourceManager.configureSnapshot(animationType: .none)
                if !self.scrollCoordinator.handleNewMessageDisplay()
                {
                    self.scrollToNewestMessageAfterPendingTransitions()
                }
            }
        } else {
            dataSourceManager.configureSnapshot(animationType: .none)
            if !scrollCoordinator.handleNewMessageDisplay() {
                scrollToNewestMessageAfterPendingTransitions()
            }
        }
    }

    func scrollToNewestMessageAfterPendingTransitions()
    {
        if rootView.inputBarHeader != nil
        {
            scrollCoordinator.scheduleScrollToNewestFlight()
        } else {
            scrollCoordinator.scrollToNewestMessage(animated: true)
        }
    }

    @objc func addPicture()
    {
        let cameraAvailable = PermissionManager.shared.isCameraAvailable()
        
        alertPresenter.presentImageSourceOptions(from: self.presentingViewController!,
                                                 cameraAvailable: cameraAvailable)
        {
            PermissionManager.shared.requestCameraPermision() { granted in
                Task { @MainActor in
                    if granted {
                        self.openCamera()
                    } else {
                        self.alertPresenter.presentPermissionDeniedAlert(from: self.presentingViewController!,
                                                                         for: .camera)
                    }
                }
            }
        } onGallery: {
            Task { @MainActor in
                self.configurePhotoPicker()
            }
        }
    }

    func openCamera()
    {
        let picker = UIImagePickerController()
        picker.delegate = self
        picker.sourceType = .camera
        picker.allowsEditing = true
        picker.cameraCaptureMode = .photo
        presentingViewController?.present(picker, animated: true)
    }

    func configurePhotoPicker()
    {
        var configuration = PHPickerConfiguration()
        configuration.selectionLimit = 1
        configuration.filter = .images
        let pickerVC = PHPickerViewController(configuration: configuration)
        pickerVC.delegate = self
        presentingViewController?.present(pickerVC, animated: true)
    }

    func getTrimmedString() -> String {
        return rootView.messageTextView.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func removeTextViewText() {
        rootView.messageTextView.text.removeAll()
    }
    func callTextViewDidChange() {
        let textView = rootView.messageTextView
        inputMessageTextViewDelegate.textViewDidChange(textView)
    }

    func preparePhotoForSending(_ photo: UIImage)
    {
        Task { @MainActor in
            guard let imageThumbnail = await photo.byPreparingThumbnail(ofSize: CGSize(width: 80, height: 80)) else {return}
            self.handleContextMenuSelectedAction(
                actionOption: .image(imageThumbnail))
            self.messageImage = photo
        }
    }

    func handleContextMenuSelectedAction(
        actionOption: InputBarHeaderView.Mode
    )
    {
        self.rootView.setupInputBarHeaderView(mode: actionOption)
        gestureHandler.addGestureToCloseBtn()
        self.rootView.messageTextView.becomeFirstResponder()
        self.inputMessageTextViewDelegate.textViewDidChange(self.rootView.messageTextView)

        if case .image(_) = actionOption,
           self.rootView.sendMessageButton.isHidden
        {
            self.rootView.toggleVoiceRecButtonVisibility(false)
        }
    }
}

extension ChatRoomMessageComposer: UIImagePickerControllerDelegate, UINavigationControllerDelegate
{
    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey : Any])
    {
        picker.dismiss(animated: true)
        
        if let image = info[.editedImage] as? UIImage
        {
            self.preparePhotoForSending(image)
            return
        }
        
        if let image = info[.originalImage] as? UIImage
        {
            self.preparePhotoForSending(image)
        }
    }
}

extension ChatRoomMessageComposer: PHPickerViewControllerDelegate
{
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        
        results.forEach { result in
            result.itemProvider.loadObject(ofClass: UIImage.self) { [weak self] reading, error in
                
                guard let self = self,
                      let image = reading as? UIImage, error == nil else {
                    print("Could not read image!")
                    return
                }
                
                self.preparePhotoForSending(image)
            }
        }
    }
}

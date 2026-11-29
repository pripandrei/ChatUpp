//
//  ProfileEditingListCell.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 12/15/24.
//

import UIKit

//MARK: - CUSTOM LIST CELL
class ProfileEditingListCell: UICollectionViewListCell, UITextFieldDelegate
{
    var textField: UITextField!

    private var isNumericOnly = false

    var onTextChanged: ((String) -> Void)?
    
    override func updateConfiguration(using state: UICellConfigurationState)
    {
        var newConfiguration = UIBackgroundConfiguration.listGroupedCell().updated(for: state)
        let customColor = ColorScheme.listCellBackgroundColor
        newConfiguration.backgroundColor = customColor
        backgroundConfiguration = newConfiguration
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        textField = makeTextField()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func makeTextField() -> UITextField
    {
        let frame = CGRect(
            origin: CGPoint.zero,
            size: CGSize(width: self.bounds.width, height: self.bounds.height)
        )
        let textfield = UITextField(frame: frame)
        textfield.delegate = self
        textfield.textColor = ColorScheme.textFieldTextColor
        textfield.layer.sublayerTransform = CATransform3DMakeTranslation(20, 0, 0)
        self.contentView.addSubview(textfield)

        return textfield
    }

    func textField(_ textField: UITextField,
                   shouldChangeCharactersIn range: NSRange,
                   replacementString string: String) -> Bool
    {
        if isNumericOnly && !isValidNumericReplacement(string, in: textField, range: range)
        {
            return false
        }

        if let text = textField.text as NSString?
        {
            let updatedText = text.replacingCharacters(in: range, with: string)
            onTextChanged?(updatedText as String)
        }
        return true
    }

    private func isValidNumericReplacement(_ replacement: String,
                                           in textField: UITextField,
                                           range: NSRange) -> Bool
    {
        let allowedCharacters = CharacterSet(charactersIn: "0123456789")
        guard replacement.rangeOfCharacter(from: allowedCharacters.inverted) == nil else {return false}

        // allow a single "+" only as the very first character
        if replacement.contains("+")
        {
            let isAtStart = range.location == 0 && (textField.text?.isEmpty ?? true)
            return isAtStart && replacement == "+"
        }
        return true
    }
    
    private func createAttributedPlaceholder(with text: String) -> NSAttributedString
    {
        return NSAttributedString(string: text,
                                  attributes: [.foregroundColor : ColorScheme.textFieldPlaceholderColor])
    }
    
    
    private func createAttributedText(with text: String) -> NSAttributedString
    {
        return NSAttributedString(string: text)
    }
    
    func configureCell(with textFieldText: String?,
                       placeholder: ProfileEditingViewModel.ProfileEditingItemsPlaceholder)
    {
        textField.attributedPlaceholder = createAttributedPlaceholder(with: placeholder.rawValue)
        isNumericOnly = placeholder == .phone
        
        if let textFieldText { textField.attributedText = createAttributedText(with: textFieldText) }
        
        switch placeholder {
        case .phone: textField.keyboardType = .numberPad
        case .username:
            textField.isUserInteractionEnabled = false
            accessories = [
                .disclosureIndicator(displayed: .always,
                                     options: .init(isHidden: false,
                                                    reservedLayoutWidth: .custom(30),
                                                    tintColor: .systemGray))]
        default:
            accessories.removeAll();
            textField.isUserInteractionEnabled = true
        }
    }
}

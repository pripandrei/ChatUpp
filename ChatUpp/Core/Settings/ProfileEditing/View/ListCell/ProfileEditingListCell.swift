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
    private var clearTextButton: UIButton!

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
        clearTextButton = makeClearTextButton()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews()
    {
        super.layoutSubviews()
        layoutTextFieldAndClearButton()
    }

    private func layoutTextFieldAndClearButton()
    {
        let horizontalInset: CGFloat = 20
        let buttonSize: CGFloat = 26
        let showClearButton = textField.isFirstResponder

        clearTextButton.isHidden = !showClearButton

        // while editing, the field shrinks to leave room for the clear button
        let textFieldTrailingInset = showClearButton ? horizontalInset + buttonSize + 10 : horizontalInset

        textField.frame = CGRect(x: horizontalInset,
                                 y: 0,
                                 width: bounds.width - horizontalInset - textFieldTrailingInset,
                                 height: bounds.height)

        clearTextButton.frame = CGRect(x: bounds.width - horizontalInset - buttonSize,
                                       y: (bounds.height - buttonSize) / 2,
                                       width: buttonSize,
                                       height: buttonSize)
    }

    private func makeTextField() -> UITextField
    {
        let textfield = UITextField()
        textfield.delegate = self
        textfield.textColor = ColorScheme.textFieldTextColor
        self.contentView.addSubview(textfield)

        return textfield
    }

    private func makeClearTextButton() -> UIButton
    {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        button.tintColor = ColorScheme.textFieldPlaceholderColor
        button.isHidden = true
        button.addTarget(self, action: #selector(clearTextField), for: .touchUpInside)
        self.contentView.addSubview(button)

        return button
    }

    @objc private func clearTextField()
    {
        textField.text = ""
        onTextChanged?("")
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        setNeedsLayout()
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        setNeedsLayout()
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

//
//  File.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 9/22/23.
//

import Foundation
import UIKit

enum CredentialsError: Error {
    case emptyMail
    case invalidMail
    case empyPassword
    case shortPassword

    var errorMessage: String {
        switch self {
        case .emptyMail:
            return "Mail is empty"
        case .invalidMail:
            return "The email address is badly formatted"
        case .empyPassword:
            return "Password is empty"
        case .shortPassword:
            return "Password must not be shorter than 6 characters"
        }
    }
}

protocol EmailValidator
{
    var email: String { get set }
    var password: String { get set }
    func validateEmailCredentials() throws
}

extension EmailValidator
{
    func validateEmailCredentials() throws {
        guard !email.isEmpty else {
            throw CredentialsError.emptyMail
        }
        guard isValidEmailFormat(email) else {
            throw CredentialsError.invalidMail
        }
        guard !password.isEmpty else {
            throw CredentialsError.empyPassword
        }
        guard password.count > 6 else {
            throw CredentialsError.shortPassword
        }
    }

    private func isValidEmailFormat(_ email: String) -> Bool {
        let emailPredicate = NSPredicate(format: "SELF MATCHES %@", "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,64}")
        return emailPredicate.evaluate(with: email)
    }
}

final class CredentialsValidator: NSObject {
    
    var mail: UITextField
    var pass: UITextField
    
    var validator: EmailValidator
    
    init(mailField: UITextField, passwordField: UITextField, validator: EmailValidator) {
        self.validator = validator
        self.mail = mailField
        self.pass = passwordField
        self.pass.isSecureTextEntry = true
    }
}

// MARK: - Text Field Delegate

extension CredentialsValidator: UITextFieldDelegate {
    
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        return textFieldShouldSwitchSelection(textField)
    }
    
    func textFieldDidChangeSelection(_ textField: UITextField) {
        if let text = textField.text {
            switch textField {
            case mail: validator.email = text
            case pass: validator.password = text
            default: break
            }
        }
    }
    
    // Custom function
    private func textFieldShouldSwitchSelection(_ textField: UITextField) -> Bool
    {
        if textField == mail,
           let mailText = textField.text, !mailText.isEmpty,
           let passwordText = pass.text, passwordText.isEmpty
        {
            return pass.becomeFirstResponder()
        }
        return textField.resignFirstResponder()
    }
}

// MARK: - Validation

extension CredentialsValidator
{
    func validate() -> CredentialsError? {
        do {
            try validator.validateEmailCredentials()
            return nil
        } catch let error as CredentialsError {
            switch error {
            case .emptyMail, .invalidMail:
                mail.becomeFirstResponder()
            case .empyPassword:
                pass.becomeFirstResponder()
            case .shortPassword:
                break
            }
            return error
        } catch {
            return nil
        }
    }
}



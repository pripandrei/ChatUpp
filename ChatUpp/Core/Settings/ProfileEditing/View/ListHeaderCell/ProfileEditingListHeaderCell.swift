//
//  CollectionViewListHeader.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 12/28/23.
//

import UIKit

//MARK: - CUSTOM HEADER CELL
// This custom header is for both settings and profile editin VC's
class ProfileEditingListHeaderCell: UICollectionViewListCell {
    
    lazy var stackView: UIStackView = {
        let stackView = UIStackView()
        stackView.axis = .vertical
        stackView.alignment = .center
        
        stackView.addArrangedSubview(imageView)
        stackView.addArrangedSubview(nameLabel)
        stackView.setCustomSpacing(12, after: imageView)
        stackView.setCustomSpacing(3, after: nameLabel)
        
        addSubview(stackView)
    
        return stackView
    }()
    
    let imageView: UIImageView = {
        let imageView = UIImageView()
        imageView.layer.cornerRadius = 10
        imageView.clipsToBounds = true
        imageView.isUserInteractionEnabled = true
        imageView.translatesAutoresizingMaskIntoConstraints = false
        return imageView
    }()
    
    var nameLabel: UILabel = {
        let name = UILabel()
        name.textAlignment = .center
        name.textColor = .white
        name.font = UIFont(name: "Helvetica", size: 25)
        name.translatesAutoresizingMaskIntoConstraints = false
        return name
    }()
    
    // Phone number and username
    let additionalCredentials: UILabel = {
        let name = UILabel()
        name.textAlignment = .center
        name.textColor = .white
        name.font = UIFont(name: "Helvetica", size: 18)
        name.translatesAutoresizingMaskIntoConstraints = false
        return name
    }()
    
    let newPhotoLabel: UILabel = {
        let name = UILabel()
        name.text = "Set New Photo"
        name.textAlignment = .center
        name.textColor = #colorLiteral(red: 0.6000000238, green: 0.6000000238, blue: 0.6000000238, alpha: 1)
        name.font = UIFont(name: "Helvetica", size: 18)
        name.isUserInteractionEnabled = true
        name.translatesAutoresizingMaskIntoConstraints = false
        return name
    }()

    private var nameLabelEdgeConstraints: [NSLayoutConstraint] = []
    private var credentialsEdgeConstraints: [NSLayoutConstraint] = []
    private var hasLimitedTextLabelsWidth = false
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        
        setupStackViewConstraints()
        setupImageConstraints()
        setupNameConstraints()
    }
    
    
    func setupStackViewConstraints() {
        stackView.translatesAutoresizingMaskIntoConstraints = false
        
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -25),
        ])
    }
    
    func setupImageConstraints() {
        NSLayoutConstraint.activate([
            imageView.heightAnchor.constraint(equalToConstant: 110),
            imageView.widthAnchor.constraint(equalToConstant: 110),
        ])
    }
    
    func setupNameConstraints() {
        let leading = nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor)
        let trailing = nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor)
        nameLabelEdgeConstraints = [leading, trailing]

        NSLayoutConstraint.activate([
            leading,
            trailing,
            nameLabel.heightAnchor.constraint(equalToConstant: 30),
        ])
    }

    func setupAdditionalCredentialsConstraints() {
        stackView.addArrangedSubview(additionalCredentials)

        let leading = additionalCredentials.leadingAnchor.constraint(equalTo: leadingAnchor)
        let trailing = additionalCredentials.trailingAnchor.constraint(equalTo: trailingAnchor)
        credentialsEdgeConstraints = [leading, trailing]

        NSLayoutConstraint.activate([
            leading,
            trailing,
            additionalCredentials.heightAnchor.constraint(equalToConstant: 20),
        ])
    }

    /// Used by Settings: keeps name & credentials text within 70% of screen width, centered
    func limitTextLabelsWidth()
    {
        guard !hasLimitedTextLabelsWidth else {return}
        hasLimitedTextLabelsWidth = true

        NSLayoutConstraint.deactivate(nameLabelEdgeConstraints + credentialsEdgeConstraints)

        let textWidth = UIScreen.main.bounds.width * 0.7
        NSLayoutConstraint.activate([
            nameLabel.widthAnchor.constraint(equalToConstant: textWidth),
            nameLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            additionalCredentials.widthAnchor.constraint(equalToConstant: textWidth),
            additionalCredentials.centerXAnchor.constraint(equalTo: centerXAnchor),
        ])
    }
    
    func setupNewPhotoConstraints() {
        addSubview(newPhotoLabel)
        
        NSLayoutConstraint.activate([
            newPhotoLabel.topAnchor.constraint(equalTo: imageView.bottomAnchor, constant: 12),
            newPhotoLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            newPhotoLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            newPhotoLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20),
        ])
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

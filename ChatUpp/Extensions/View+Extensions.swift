//
//  View+Extensions.swift
//  ChatUpp
//
//  Created by Andrei Pripa on 6/12/25.
//

import SwiftUI
import LoaderUI

extension View
{
    func errorAlert(title: String,
                    message: String,
                    isPresented: Binding<Bool>) -> some View {
        self.alert(title, isPresented: isPresented) {
            Button("Ok", role: .cancel) {
                isPresented.wrappedValue = false
            }
        } message: {
            Text(message)
        }
    }
    
    func isLoading(_ loading: Bool) -> some View
    {
        ZStack
        {
            self
            
            if loading
            {
                CircleStrokeSpin()
                    .frame(width: 50, height: 50)
                    .foregroundStyle(Color.blue)
            }
        }
    }
    
    func textField(_ text: Binding<String>,
                           placeholder: String) -> some View
    {
        return TextField("",
                         text: text,
                         prompt: Text(verbatim: placeholder).foregroundColor(Color(ColorScheme.textFieldPlaceholderColor)))
        .foregroundStyle(Color(ColorScheme.textFieldTextColor))
    }
    
    @ViewBuilder
    func glassCapsule(withCustomColor: Color = .blue) -> some View
    {
        if #available(iOS 26.0, *)
        {
            self.glassEffect(.regular.interactive())
        } else {
            self.background {
                BlurView(style: .systemThinMaterialDark)
                    .background(Color(ColorScheme.incomingReplyToMessageBackgroundColor).opacity(0.5))
                    .clipShape(.capsule)
            }
        }
    }
}

struct AlertModifier: ViewModifier
{
    @Binding var isPresented: Bool
    var message: String
    
    func body(content: Content) -> some View {
        content.alert("Network Error", isPresented: $isPresented) {
            Button("Ok", role: .none) {
                isPresented = false
            }
        } message: {
            Text(message)
        }
    }
}

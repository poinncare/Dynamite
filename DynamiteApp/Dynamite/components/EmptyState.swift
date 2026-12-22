//
//  EmptyState.swift
//
// Created by Harsh Vardhan  Goswami  on  04/08/24.
//

import SwiftUI

struct EmptyStateView: View {
    var message: String

    var body: some View {
        Text(message)
            .font(.notch(size: 14))
            .foregroundColor(.gray)
            .transition(.blurReplace.animation(.spring(.bouncy(duration: 0.3))))
    }
}

#Preview {
    EmptyStateView(message: "Play some music babies")
}

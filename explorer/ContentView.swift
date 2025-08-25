//
//  ContentView.swift
//  explorer
//
//  Created by Martin Puškáč on 24/08/2025.
//

import SwiftUI

struct ContentView: View {
    private let homeURL = FileManager.default.homeDirectoryForCurrentUser

    var body: some View {
        HStack(spacing: 0) {
            DirectoryPaneView(initialURL: homeURL)
                .frame(minWidth: 480)
            Divider()
            DirectoryPaneView(initialURL: homeURL)
                .frame(minWidth: 480)
        }
        .ignoresSafeArea(.all, edges: .bottom)
    }
}

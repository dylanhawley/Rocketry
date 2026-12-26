//
//  AboutView.swift
//  Rocketry
//
//  Created by Dylan Hawley on 12/31/24.
//

import SwiftUI

struct AboutView: View {
    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "N/A"
    }
    
    private var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "N/A"
    }
    
    var body: some View {
        Form {
            // MARK: - App Information
            Section(header: Text("App Information")) {
                HStack {
                    Text("Version")
                    Spacer()
                    Text(appVersion)
                }
                HStack {
                    Text("Build")
                    Spacer()
                    Text(buildNumber)
                }
                Link("Rate Rocketry", destination: URL(string: "https://apps.apple.com/app/id6738462173?action=write-review")!)
            }
            
            // MARK: - Developer Info
            Section(header: Text("Developer")) {
                Text("Dylan Hawley")
                Link("Contact Developer", destination: URL(string: "mailto:dylanthomashawley@gmail.com")!)
            }
        }
        .navigationTitle("About")
    }
}

#Preview {
    AboutView()
}

import DashCamCore
import SwiftUI

/// The name and the password of the camera's Wi-Fi, typed in once so that Connect can ask iOS to join it.
struct WiFiScreen: View {
    private enum Field {
        case name
        case password
    }

    /// What LAMAX sets at the factory, by the T10's manual.
    private static let factoryPassword = "12345678"

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var password = ""
    @FocusState private var focus: Field?

    var body: some View {
        let typed = CameraWiFi(name: name, password: password)
        ScrollView {
            VStack(spacing: 14) {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        IconTile(systemImage: "wifi.router")
                        TextField("Wi-Fi name", text: $name)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.next)
                            .focused($focus, equals: .name)
                            .onSubmit { focus = .password }
                    }
                    .frame(minHeight: 54)
                    Divider().overlay(Theme.divider).padding(.leading, 42)
                    HStack(spacing: 12) {
                        IconTile(systemImage: "key")
                        TextField("Password", text: $password)
                            .font(.body.monospaced())
                            .keyboardType(.asciiCapable)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .focused($focus, equals: .password)
                    }
                    .frame(minHeight: 54)
                }
                .padding(.horizontal, 14)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Corner.card, style: .continuous))
                QuietLine("The camera's display shows both. Connect then joins the Wi-Fi by itself.", systemImage: "info.circle")
                Button("Save") {
                    model.log.add(.user, "tap Save for the Wi-Fi \(typed.name)")
                    model.save(typed)
                    if model.cameraWiFi == typed {
                        dismiss()
                    }
                }
                .buttonStyle(.action(.primary, wide: true))
                .disabled(!typed.isUsable || typed == model.cameraWiFi)
                if model.cameraWiFi != nil {
                    Button("Forget this Wi-Fi") {
                        model.log.add(.user, "tap Forget this Wi-Fi")
                        model.forgetWiFi()
                        dismiss()
                    }
                    .buttonStyle(.action(.destructive, wide: true))
                }
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle("Camera's Wi-Fi")
        .navigationBarTitleDisplayMode(.inline)
        .logged(as: "Camera's Wi-Fi")
        .onAppear {
            name = model.cameraWiFi?.name ?? ""
            password = model.cameraWiFi?.password ?? Self.factoryPassword
        }
    }
}

import SwiftUI

private let palette = KitPalette.standard

struct GamepadSheetView: View {
    let store: WorkspaceStore

    private var settings: GamepadSettings {
        store.gamepad.settings
    }

    var body: some View {
        KitSheet(title: "Gamepad") {
            store.setGamepadSheet(isPresented: false)
        } content: {
            KitScrollPage {
                VStack(spacing: 10) {
                    KitCard {
                        if store.canUseDirectGamepad { directRow }
                        moveRow
                        if TiltReader.isAvailable {
                            tiltRow
                        }
                        if !store.usesDirectGamepad { speedRow }
                    }
                    KitFooter(text: "To aim and fire with one thumb, drag from a button on the right.")
                }
                if !store.usesDirectGamepad {
                    VStack(spacing: 10) {
                        KitSectionHeader(title: "Keys on the Mac")
                        KitCard {
                            ForEach(GamepadPart.allCases, id: \.self, content: keyRow)
                        }
                        KitFooter(text: "Each Mac app keeps its own keys and places.")
                    }
                    KitCard {
                        KitRow(title: "Original Keys") {
                            store.changeGamepadSettings { $0.keys = [:] }
                        } trailing: {
                            EmptyView()
                        }
                    }
                }
            }
        }
    }

    private var directRow: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "gamecontroller.fill", tint: .blue),
            title: "Use a Virtual Gamepad",
            subtitle: "For games that read HID controllers. Turn off to use the keyboard and mouse."
        ) {
            Toggle("Use a Virtual Gamepad", isOn: Binding(
                get: { store.usesDirectGamepad },
                set: { store.setDirectGamepad($0) }
            ))
            .labelsHidden()
        }
    }

    private var moveRow: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "arrow.up.and.down.and.arrow.left.and.right", tint: .blue),
            title: "Move the Controls",
            subtitle: "Drag each control to a new place."
        ) {
            store.setGamepadSheet(isPresented: false)
            store.setGamepadMoving(true)
        } trailing: {
            KitChevron()
        }
        .disabled(store.blockedPanel != nil)
        .environment(\.isKitRowDimmed, store.blockedPanel != nil)
    }

    private var tiltRow: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "steeringwheel", tint: .green),
            title: "Tilt to Steer",
            subtitle: "Hold this device on its side and turn it like a wheel to go left and right."
        ) {
            Toggle("Tilt to Steer", isOn: Binding(
                get: { settings.steersByTilt },
                set: { isOn in store.changeGamepadSettings { $0.steersByTilt = isOn } }
            ))
            .labelsHidden()
        }
    }

    private var speedRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Turn Speed")
                .font(.body)
                .foregroundStyle(palette.textPrimary.color)
                .accessibilityHidden(true)
            Slider(
                value: Binding(
                    get: { settings.turnSpeed },
                    set: { speed in store.changeGamepadSettings { $0.turnSpeed = speed } }
                ),
                in: GamepadSettings.turnSpeeds
            ) {
                Text("Turn Speed")
            } minimumValueLabel: {
                Image(systemName: "tortoise.fill").accessibilityHidden(true)
            } maximumValueLabel: {
                Image(systemName: "hare.fill").accessibilityHidden(true)
            }
            .foregroundStyle(palette.textSecondary.color)
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
    }

    private func keyRow(_ part: GamepadPart) -> some View {
        KitRow(title: part.title) {
            Picker(selection: Binding(
                get: { settings.key(for: part) },
                set: { key in store.changeGamepadSettings { $0.keys[part] = key } }
            )) {
                ForEach(GameKey.choices, id: \.self) { key in
                    Text(verbatim: key.title).tag(Optional(key))
                }
            } label: {
                Text(part.title)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(palette.textAction.color)
        }
    }
}

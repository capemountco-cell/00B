import SwiftUI
import PhotosUI
import BenterCore

struct NewRaceSheet: View {
    enum Mode: Hashable { case photo, text, manual }

    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let onCreate: (Race) -> Void

    @State private var mode: Mode = .photo
    @State private var photoItem: PhotosPickerItem?
    @State private var imageBase64: String?
    @State private var pasted = ""
    @State private var track = ""
    @State private var raceNumber = 1
    @State private var distance = ""
    @State private var surface = "Dirt"
    @State private var fieldSize = 8
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Page(glow: 0.3) {
                PageHeader(eyebrow: "New race", title: "How do you want to add it?")
                ChipRow(options: [(Mode.photo, "Screenshot"), (Mode.text, "Paste text"), (Mode.manual, "By hand")],
                        selection: $mode)
                switch mode {
                case .photo: photoPanel
                case .text: textPanel
                case .manual: manualPanel
                }
                if let problem {
                    Text(problem)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Palette.bad)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: submit) {
                    if working {
                        HStack(spacing: 10) { ProgressView().tint(.black); Text("Reading the card") }
                    } else {
                        Text(mode == .manual ? "Create race" : "Read the card")
                    }
                }
                .buttonStyle(PillButtonStyle())
                .disabled(!canSubmit || working)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(.ultraThinMaterial)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .inlineTitle()
        }
        .sheetSizing()
        .preferredColorScheme(.dark)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            problem = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let encoded = ImageCoding.jpegBase64(from: data) {
                    imageBase64 = encoded
                } else {
                    imageBase64 = nil
                    problem = "Couldn't open that photo. Try another."
                }
            }
        }
    }

    private var photoPanel: some View {
        GlassPanel {
            BodyText("Take a screenshot of the race card in TwinSpires, FanDuel Racing or any program, with runner names and odds visible.")
            PhotosPicker(selection: $photoItem, matching: .images) {
                Label(imageBase64 == nil ? "Choose a screenshot" : "Screenshot ready. Choose another",
                      systemImage: imageBase64 == nil ? "photo.on.rectangle" : "checkmark.circle.fill")
            }
            .buttonStyle(PillButtonStyle(kind: .secondary))
        }
    }

    private var textPanel: some View {
        GlassPanel {
            HStack {
                SectionLabel("Race card text")
                Spacer()
                Button("Paste") { if let t = Clipboard.text { pasted = t } }
                    .font(.system(size: 16, weight: .semibold))
                    .frame(minWidth: 60, minHeight: 44)
                    .contentShape(Rectangle())
            }
            TextEditor(text: $pasted)
                .font(.system(size: 16))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 180)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.04)))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.hairline))
            BodyText("Paste entries copied from a web page or email. Names and odds are enough.")
        }
    }

    private var manualPanel: some View {
        GlassPanel {
            Field(label: "Track", prompt: "Aqueduct", text: $track).wordsKeyboard()
            Field(label: "Distance", prompt: "6 furlongs", text: $distance)
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("Surface")
                ChipRow(options: [("Dirt", "Dirt"), ("Turf", "Turf"), ("Synthetic", "Synthetic")], selection: $surface)
            }
            Stepper(value: $raceNumber, in: 1...20) {
                Text("Race \(raceNumber)").font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
            }
            .frame(minHeight: 44)
            Stepper(value: $fieldSize, in: 2...20) {
                Text("\(fieldSize) runners").font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
            }
            .frame(minHeight: 44)
        }
    }

    private var canSubmit: Bool {
        switch mode {
        case .photo: return imageBase64 != nil
        case .text: return pasted.trimmingCharacters(in: .whitespacesAndNewlines).count >= 10
        case .manual: return true
        }
    }

    private func submit() {
        problem = nil
        if mode == .manual {
            let runners = (1...fieldSize).map { n -> Runner in
                var r = Runner(number: n, name: "Runner \(n)")
                r.set(.post, Double(n))
                return r
            }
            let race = Race(track: track.trimmingCharacters(in: .whitespaces), raceNumber: raceNumber,
                            distance: distance.trimmingCharacters(in: .whitespaces), surface: surface, runners: runners)
            dismiss()
            onCreate(race)
            return
        }
        working = true
        let text = mode == .text ? pasted : nil
        let image = mode == .photo ? imageBase64 : nil
        Task {
            do {
                let race = try await store.readCard(text: text, imageBase64: image)
                working = false
                dismiss()
                onCreate(race)
            } catch {
                working = false
                problem = error.localizedDescription
            }
        }
    }
}

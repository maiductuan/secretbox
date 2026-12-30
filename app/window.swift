// SecretBox main window.
import SwiftUI

func projectOf(_ name: String) -> String {
    name.lastIndex(of: "/").map { String(name[..<$0]) } ?? "(other)"
}

func keyOf(_ name: String) -> String {
    String(name.split(separator: "/").last ?? "")
}

// One color per folder, derived from its name so it stays stable across launches.
func folderColor(_ project: String) -> Color {
    let palette: [Color] = [.indigo, .blue, .teal, .green, .orange, .pink, .purple, .red]
    return palette[project.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palette.count]
}

let brand = LinearGradient(
    colors: [Color(red: 0.36, green: 0.33, blue: 0.93), Color(red: 0.58, green: 0.28, blue: 0.86)],
    startPoint: .topLeading, endPoint: .bottomTrailing)

final class Store: ObservableObject {
    @Published var names: [String] = []
    @Published var error = ""
    @Published var folder: String?
    @Published var running = false
    @Published var lastLog = ""
    @Published var revealed: [String: String] = [:]
    @Published var selected: String?  // folder being viewed, nil = all
    @Published var copied: String?  // just copied, to show a checkmark
    // Folders created by hand, stored separately because an empty one has no secrets.
    @Published var folders = UserDefaults.standard.stringArray(forKey: "folders") ?? [] {
        didSet { UserDefaults.standard.set(folders, forKey: "folders") }
    }

    var projects: [String] { Set(names.map(projectOf)).union(folders).sorted() }

    func reload() {
        do {
            names = try listSecrets()
            error = ""
        } catch let failure {
            names = []
            error = "Cannot read the list: \(failure.localizedDescription)"
        }
        revealed = [:]  // values may have changed
    }
}

struct Sidebar: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

struct IconButton: View {
    let icon: String
    let help: String
    var color: Color = .secondary
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(hover && color == .secondary ? .primary : color)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(hover ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hover = $0 }
    }
}

struct SecretCard: View {
    let name: String
    @ObservedObject var store: Store
    unowned let app: App
    @State private var hover = false

    var body: some View {
        let project = projectOf(name)
        HStack(spacing: 12) {
            Image(systemName: "key.fill")
                .foregroundColor(folderColor(project))
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 9).fill(folderColor(project).opacity(0.15)))
            VStack(alignment: .leading, spacing: 3) {
                Text(keyOf(name)).font(.system(size: 13, weight: .semibold, design: .monospaced))
                Text(project).font(.system(size: 11)).foregroundColor(.secondary)
            }
            .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 12)
            Text(store.revealed[name] ?? "••••••••••")
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(1).truncationMode(.tail)
                .foregroundColor(.secondary)
                .frame(maxWidth: 200, alignment: .trailing)
            HStack(spacing: 2) {
                IconButton(icon: store.revealed[name] == nil ? "eye" : "eye.slash", help: "Show / hide") {
                    app.toggleReveal(name)
                }
                IconButton(icon: store.copied == name ? "checkmark" : "doc.on.doc",
                           help: "Copy (cleared after 30 seconds)",
                           color: store.copied == name ? .green : .secondary) { app.copy(name) }
                IconButton(icon: "pencil", help: "Edit name, folder, value") { app.editSecret(name) }
                IconButton(icon: "trash", help: "Delete") { app.remove(name) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .stroke(hover ? folderColor(project).opacity(0.55) : Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(hover ? 0.10 : 0.04), radius: hover ? 6 : 2, y: 1)
        .onHover { hover = $0 }
    }
}

struct MainView: View {
    @ObservedObject var store: Store
    unowned let app: App
    @State private var search = ""

    var visible: [String] {
        store.names.filter {
            (store.selected == nil || projectOf($0) == store.selected)
                && (search.isEmpty || $0.localizedCaseInsensitiveContains(search))
        }.sorted()
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 220).background(Sidebar())
            Divider()
            VStack(spacing: 0) {
                header
                content
                footer
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .ignoresSafeArea()  // content extends under the transparent title bar
        .frame(minWidth: 700, minHeight: 440)
    }

    var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34)
                Text("SecretBox").font(.system(size: 16, weight: .bold))
            }
            .padding(.horizontal, 14)
            .padding(.top, 44)  // leave room for the traffic light buttons
            .padding(.bottom, 16)

            Text("FOLDERS")
                .font(.system(size: 10, weight: .semibold)).foregroundColor(.secondary)
                .padding(.horizontal, 18).padding(.bottom, 6)
            ScrollView {
                VStack(spacing: 2) {
                    projectRow("All", nil, store.names.count)
                    ForEach(store.projects, id: \.self) { p in
                        let count = store.names.filter { projectOf($0) == p }.count
                        projectRow(p, p, count)
                            .contextMenu {
                                if count == 0 {
                                    Button("Delete Empty Folder") {
                                        store.folders.removeAll { $0 == p }
                                        if store.selected == p { store.selected = nil }
                                    }
                                }
                            }
                    }
                }
                .padding(.horizontal, 10)
            }
            Button { app.newFolder() } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundColor(.secondary)
            .padding(16)
        }
    }

    func projectRow(_ title: String, _ value: String?, _ count: Int) -> some View {
        let active = store.selected == value
        return Button { store.selected = value } label: {
            HStack(spacing: 8) {
                Image(systemName: value == nil ? "square.grid.2x2.fill" : "folder.fill")
                    .foregroundColor(active ? .white : value.map(folderColor) ?? .accentColor)
                    .frame(width: 18)
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("\(count)")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 7).padding(.vertical, 1)
                    .background(Capsule().fill((active ? Color.white : Color.primary).opacity(active ? 0.22 : 0.07)))
            }
            .foregroundColor(active ? .white : .primary)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .background {
                if active { RoundedRectangle(cornerRadius: 8).fill(brand) }
            }
        }
        .buttonStyle(.plain)
    }

    var header: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("Search secrets…", text: $search).textFieldStyle(.plain)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.1)))
            IconButton(icon: "arrow.clockwise", help: "Reload") { store.reload() }
            primaryButton("Add Secret", "plus") { app.addSecret(prefix: store.selected) }
        }
        .padding(.horizontal, 18)
        .padding(.top, 36)
        .padding(.bottom, 12)
    }

    func primaryButton(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9).fill(brand))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder var content: some View {
        if !store.error.isEmpty {
            Text(store.error).foregroundColor(.red).padding(.horizontal, 18)
        }
        if visible.isEmpty {
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 88, height: 88)
                Text(search.isEmpty ? "No secrets yet" : "No matches")
                    .font(.system(size: 17, weight: .semibold))
                Text(search.isEmpty ? "Add one, or choose a code folder to auto-save from .env files."
                                    : "Try another search.")
                    .foregroundColor(.secondary)
                if search.isEmpty {
                    primaryButton("Add Secret", "plus") { app.addSecret(prefix: store.selected) }
                        .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 9) {
                    ForEach(visible, id: \.self) { SecretCard(name: $0, store: store, app: app) }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 4)
            }
        }
    }

    var footer: some View {
        HStack(spacing: 10) {
            Circle().fill(store.running ? Color.green : Color.gray.opacity(0.6))
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                if let dir = store.folder {
                    Text("\(store.running ? "Auto-saving from" : "Stopped"): \((dir as NSString).abbreviatingWithTildeInPath)")
                    if !store.lastLog.isEmpty {
                        Text(store.lastLog).font(.caption).foregroundColor(.secondary)
                    }
                } else {
                    Text("Auto-save from .env files: off")
                }
            }
            .font(.system(size: 12))
            .lineLimit(1).truncationMode(.middle)
            Spacer()
            if store.folder != nil {
                Button("Stop") { app.stopWatching() }
            }
            Button("Choose Folder…") { app.chooseFolder() }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.045)))
        .padding(12)
    }
}

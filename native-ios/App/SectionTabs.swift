import SwiftUI
import UIKit

struct PageSectionOption { let id: String; let label: String; let symbol: String }
/** Same standalone UITabBar used by the established iOS section component. */
final class PageSectionBar: UIView, UITabBarDelegate {
  let tabBar = UITabBar()
  var changed: ((String) -> Void)?
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  private var options: [PageSectionOption] = []
  private var itemsByID: [String: UITabBarItem] = [:]
  private var selection = ""
  private var reportedHeight: CGFloat?

  override init(frame: CGRect) {
    super.init(frame: frame)
    // Leave native background, selection and appearance objects untouched.
    // UIKit owns the material, selection lens, accessibility and interactions.
    tabBar.delegate = self
    tabBar.itemPositioning = .fill
    addSubview(tabBar)
  }

  func setOptions(_ incoming: [PageSectionOption]) {
    var seen = Set<String>()
    let next = incoming.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
    let sameContent = next.count == options.count && zip(next, options).allSatisfy { pair in
      pair.0.id == pair.1.id && pair.0.label == pair.1.label && pair.0.symbol == pair.1.symbol
    }
    guard !sameContent else { return }

    var nextItems: [String: UITabBarItem] = [:]
    let orderedItems = next.enumerated().map { index, option in
      let item = itemsByID[option.id] ?? UITabBarItem(title: option.label,
        image: UIImage(systemName: option.symbol), tag: index)
      let previous = options.first { $0.id == option.id }
      if previous?.label != option.label { item.title = option.label }
      if previous?.symbol != option.symbol { item.image = UIImage(systemName: option.symbol) }
      item.tag = index
      item.accessibilityIdentifier = "browse-\(option.id)"
      nextItems[option.id] = item
      return item
    }
    options = next
    itemsByID = nextItems
    tabBar.setItems(orderedItems, animated: false)
    applySelection()
    invalidateIntrinsicContentSize()
    setNeedsLayout()
  }

  func setSelection(_ id: String) {
    selection = id
    applySelection()
  }

  private func applySelection() {
    let item = itemsByID[selection] ?? options.first.flatMap { itemsByID[$0.id] }
    // Preserve native user-driven transitions when the host acknowledges a tap.
    if tabBar.selectedItem !== item { tabBar.selectedItem = item }
  }

  func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
    guard options.indices.contains(item.tag) else { return }
    let id = options[item.tag].id
    guard selection != id else { return }
    selection = id
    changed?(id)
  }

  private func naturalHeight(for width: CGFloat) -> CGFloat {
    let size = tabBar.sizeThatFits(CGSize(width: max(1, width), height: .greatestFiniteMagnitude))
    return size.height.isFinite ? max(0, size.height) : 0
  }

  override var intrinsicContentSize: CGSize {
    CGSize(width: UIView.noIntrinsicMetric, height: naturalHeight(for: bounds.width))
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    reportedHeight = nil
    invalidateIntrinsicContentSize()
    setNeedsLayout()
  }

  override func safeAreaInsetsDidChange() {
    super.safeAreaInsetsDidChange()
    invalidateIntrinsicContentSize()
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.width > 0 else { return }
    let height = naturalHeight(for: bounds.width)
    tabBar.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
    guard window != nil, height > 0, reportedHeight != height else { return }
    reportedHeight = height
    // UITabBar exposes its whole control bounds, not the private glass platter.
    // Consumers should reserve this complete natural extent, without cropping.
    // Natural native bar extent is reserved by the SwiftUI wrapper.
  }
}

struct PageSections: UIViewRepresentable {
    let options: [PageSectionOption]
    @Binding var selection: String
    func makeUIView(context: Context) -> PageSectionBar { let view = PageSectionBar(); view.backgroundColor = .clear; return view }
    func updateUIView(_ view: PageSectionBar, context: Context) {
        view.tabBar.tintColor = LibraryTheme.primary; view.tabBar.unselectedItemTintColor = LibraryTheme.muted
        view.setOptions(options); view.setSelection(selection); view.changed = { selection = $0 }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PageSectionBar, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 320, height: min(76, max(60, uiView.tabBar.sizeThatFits(CGSize(width: proposal.width ?? 320, height: 76)).height)))
    }
}
struct NativePageStyle: ViewModifier {
    func body(content: Content) -> some View {
        content.scrollContentBackground(.hidden)
            .background(Color(uiColor: LibraryTheme.bg).ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(uiColor: LibraryTheme.bg), for: .navigationBar, .tabBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }
}
extension View { func imadeoPage() -> some View { modifier(NativePageStyle()) } }
struct PageSearchField: View {
    @Binding var text: String
    var prompt = "Search"
    var verticalPadding: CGFloat = 8
    var horizontalPadding: CGFloat = 16
    var body: some View {
        NativePageSearchBar(text: $text, prompt: prompt)
            .accessibilityIdentifier("page-search-field")
            .padding(.horizontal, horizontalPadding).padding(.vertical, verticalPadding)
    }
}

/** UIKit owns the search field, clear button and adaptive Cancel placement. */
private struct NativePageSearchBar: UIViewRepresentable {
    @Binding var text: String
    let prompt: String
    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }
    func makeUIView(context: Context) -> UISearchBar {
        let bar = UISearchBar()
        bar.searchBarStyle = .minimal
        bar.delegate = context.coordinator
        bar.searchTextField.autocorrectionType = .no
        bar.searchTextField.autocapitalizationType = .none
        bar.searchTextField.clearButtonMode = .always
        bar.enablesReturnKeyAutomatically = false
        return bar
    }
    func updateUIView(_ bar: UISearchBar, context: Context) {
        context.coordinator.text = $text
        if bar.text != text { bar.text = text }
        bar.placeholder = prompt
        bar.searchTextField.accessibilityLabel = prompt
        bar.tintColor = LibraryTheme.primary
        bar.searchTextField.textColor = LibraryTheme.text
        bar.searchTextField.backgroundColor = LibraryTheme.pressed
        bar.delegate = context.coordinator
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISearchBar, context: Context) -> CGSize? {
        uiView.sizeThatFits(CGSize(width: proposal.width ?? 320, height: .greatestFiniteMagnitude))
    }
    final class Coordinator: NSObject, UISearchBarDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) { text.wrappedValue = searchText }
        func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) { searchBar.setShowsCancelButton(true, animated: true) }
        func searchBarTextDidEndEditing(_ searchBar: UISearchBar) { searchBar.setShowsCancelButton(false, animated: true) }
        // Dismiss editing without discarding the query or its results.
        func searchBarCancelButtonClicked(_ searchBar: UISearchBar) { searchBar.resignFirstResponder() }
        func searchBarSearchButtonClicked(_ searchBar: UISearchBar) { searchBar.resignFirstResponder() }
    }
}

struct PageError: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "wifi.exclamationmark").font(.title2).foregroundStyle(Color(uiColor: LibraryTheme.danger))
            VStack(alignment: .leading, spacing: 10) {
                Text("Connection unavailable").font(.headline)
                Text(message).font(.subheadline).foregroundStyle(Color(uiColor: LibraryTheme.muted))
                Button("Try again", systemImage: "arrow.clockwise", action: retry).buttonStyle(.bordered)
            }
            Spacer(minLength: 0)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: LibraryTheme.surface), in: RoundedRectangle(cornerRadius: LibraryTheme.radiusLg))
            .overlay { RoundedRectangle(cornerRadius: LibraryTheme.radiusLg).stroke(Color(uiColor: LibraryTheme.border)) }
            .padding(16)
    }
}

/** Reuse the Library heading so title metrics and page insets stay identical. */
struct LibraryPageHeading: UIViewRepresentable {
    let title: String
    var selection: GallerySelectionSummary?
    func makeUIView(context: Context) -> LibraryPageHeader {
        let view = LibraryPageHeader()
        view.subtitleLabel.isHidden = true
        view.titleLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return view
    }
    func updateUIView(_ view: LibraryPageHeader, context: Context) {
        view.titleLabel.text = selection.map { "\($0.count) selected" } ?? title
        view.setActions(selection.map { summary in [LibraryPageHeader.textButton("Done", label: "Done", action: UIAction { _ in summary.finish() })] } ?? [])
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: LibraryPageHeader, context: Context) -> CGSize? {
        uiView.systemLayoutSizeFitting(CGSize(width: proposal.width ?? 320, height: UIView.layoutFittingCompressedSize.height), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
    }
}

struct PageTitle: View {
    let title: String
    var body: some View {
        Text(title).font(.system(size: 30, weight: .bold)).lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Color(uiColor: LibraryTheme.text))
    }
}
extension View {
    func imadeoSheetTitle(_ title: String) -> some View {
        navigationTitle(title).navigationBarTitleDisplayMode(.inline).toolbar {
            ToolbarItem(placement: .principal) {
                Text(title).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(Color(uiColor: LibraryTheme.text)).accessibilityAddTraits(.isHeader)
            }
        }
    }
    @ViewBuilder func imadeoAddButton() -> some View {
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glassProminent).buttonBorderShape(.circle).tint(Color(uiColor: LibraryTheme.primary)).labelStyle(.iconOnly)
        } else {
            self.buttonStyle(.borderedProminent).buttonBorderShape(.circle).tint(Color(uiColor: LibraryTheme.primary)).labelStyle(.iconOnly)
        }
    }
    @ViewBuilder func imadeoTitle(_ title: String, visible: Bool = true) -> some View {
        if visible {
            navigationTitle(title).toolbar {
                ToolbarItem(placement: .principal) { PageTitle(title: title) }
            }
        } else { self }
    }
}

struct MediaTypeBadge: View {
    var body: some View {
        Image(systemName: NativeMediaViewerStyle.videoSymbol)
            .font(.system(size: NativeMediaViewerStyle.mediaBadgePointSize))
            .foregroundStyle(Color(uiColor: NativeMediaViewerStyle.mediaBadgeTint))
            .padding(6).accessibilityHidden(true)
    }
}

/** Preserve the destructive icon color when UIKit renders a SwiftUI menu. */
struct DestructiveActionLabel: View {
    let title: String
    @Environment(\.colorScheme) private var colorScheme
    init(_ title: String) { self.title = title }
    var body: some View {
        let traits = UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
        let image = (UIImage(systemName: "trash") ?? UIImage()).withTintColor(LibraryTheme.danger.resolvedColor(with: traits), renderingMode: .alwaysOriginal)
        Label { Text(title) } icon: { Image(uiImage: image).renderingMode(.original) }
    }
}

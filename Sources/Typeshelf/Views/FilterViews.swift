import SwiftUI

/// Type chips, style menu, natural-language search and active-filter chips for Google Fonts.
struct GoogleFilterBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var google = model.google
        CatalogFilterBar(kinds: FontKind.allCases, filter: $google.filter, interpretation: $google.interpretation,
                         catalog: google.all) { plan in
            model.selectedID = nil
            google.apply(plan)
        }
    }
}

/// The same bar for Fontshare. Fontshare has no symbol fonts, so that chip is left out.
struct FontshareFilterBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var fontshare = model.fontshare
        CatalogFilterBar(kinds: FontKind.allCases.filter { $0 != .symbols }, filter: $fontshare.filter,
                         interpretation: $fontshare.interpretation, catalog: fontshare.all) { plan in
            model.selectedID = nil
            fontshare.apply(plan)
        }
    }
}

/// Filter bar for sources whose whole catalog is filtered locally (Google Fonts, Fontshare).
struct CatalogFilterBar: View {
    let kinds: [FontKind]
    @Binding var filter: FontFilter
    @Binding var interpretation: SearchPlan?
    let catalog: [FontItem]
    let apply: (SearchPlan) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(kinds) { kind in
                            KindChip(kind: kind, isOn: filter.kinds.contains(kind)) {
                                if filter.kinds.contains(kind) { filter.kinds.remove(kind) }
                                else { filter.kinds.insert(kind) }
                            }
                        }
                    }
                }
                StyleMenu(filter: $filter)
                SmartSearchButton(catalog: catalog, apply: apply)
                if !filter.isEmpty || interpretation != nil {
                    Button("Clear") {
                        filter = FontFilter()
                        interpretation = nil
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Remove all filters")
                }
            }
            if !filter.styleFacets.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(filter.styleFacets, id: \.self) { facet in
                            FacetChip(label: facet.label) { filter = filter.removing(facet) }
                        }
                    }
                }
            }
            if let plan = interpretation {
                InterpretationLine(plan: plan) { interpretation = nil }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 9)
    }
}

/// Dafont can only be browsed list by list, so type chips jump to the matching category listing.
struct DafontFilterBar: View {
    @Environment(AppModel.self) private var model
    private let kinds: [FontKind] = [.sans, .serif, .display, .handwriting, .monospace, .symbols]

    var body: some View {
        let dafont = model.dafont
        let active = DafontMapping.kind(for: dafont.listing)
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(kinds) { kind in
                            KindChip(kind: kind, isOn: active == kind) {
                                model.selectedID = nil
                                dafont.query = ""
                                dafont.interpretation = nil
                                Task { await dafont.show(active == kind ? .topToday : DafontMapping.listing(for: kind)) }
                            }
                            .help(DafontMapping.listing(for: kind).title)
                        }
                    }
                }
                SmartSearchButton(catalog: []) { plan in
                    model.selectedID = nil
                    Task { await dafont.apply(plan) }
                }
            }
            if let plan = dafont.interpretation {
                InterpretationLine(plan: plan, dafontListing: dafont.listing) { dafont.interpretation = nil }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 9)
    }
}

// MARK: - Pieces

struct KindChip: View {
    let kind: FontKind
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(kind.label)
                .font(.system(size: 11.5, weight: isOn ? .semibold : .regular))
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .background(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary.opacity(0.6)),
                            in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(kind.longLabel)
    }
}

struct FacetChip: View {
    let label: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(label)
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
            }
            .buttonStyle(.plain)
            .help("Remove filter")
        }
        .font(.caption)
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .padding(.vertical, 2.5)
        .foregroundStyle(Color.accentColor)
        .background(Color.accentColor.opacity(0.15), in: Capsule())
    }
}

struct StyleMenu: View {
    @Binding var filter: FontFilter

    var body: some View {
        Menu {
            Picker("Weight", selection: $filter.weight) {
                Text("Any").tag(WeightFilter?.none)
                ForEach(WeightFilter.allCases) { Text($0.label).tag(WeightFilter?.some($0)) }
            }
            Picker("Width", selection: $filter.width) {
                Text("Any").tag(WidthFilter?.none)
                ForEach(WidthFilter.allCases) { Text($0.label).tag(WidthFilter?.some($0)) }
            }
            Picker("Family Size", selection: $filter.minStyles) {
                ForEach(FontFilter.styleCountOptions, id: \.self) { n in
                    Text(n == 0 ? "Any" : "\(n)+ styles").tag(n)
                }
            }
            Divider()
            Toggle("Has Italics", isOn: $filter.italics)
            Toggle("Variable Font", isOn: $filter.variable)
        } label: {
            let count = filter.styleFacets.count
            Label(count == 0 ? "Style" : "Style (\(count))", systemImage: "slider.horizontal.3")
                .labelStyle(.titleAndIcon)
        }
        .menuStyle(.borderlessButton)
        .controlSize(.small)
        .fixedSize()
        .help("Filter by weight, width, italics and more")
    }
}

/// Shows how the last description was interpreted, and why Apple Intelligence wasn't used if it wasn't.
struct InterpretationLine: View {
    let plan: SearchPlan
    var dafontListing: DafontListing?
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: plan.engine == .appleIntelligence ? "sparkles" : "text.magnifyingglass")
                .foregroundStyle(plan.engine == .appleIntelligence ? AnyShapeStyle(Color.purple) : AnyShapeStyle(.secondary))
            VStack(alignment: .leading, spacing: 2) {
                Text(text).foregroundStyle(.secondary)
                if let reason = plan.fallbackReason {
                    Text(reason).foregroundStyle(.tertiary)
                }
            }
            .lineLimit(2)
            Spacer(minLength: 4)
            Button(action: dismiss) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless)
                .foregroundStyle(.tertiary)
                .help("Dismiss")
        }
        .font(.caption)
    }

    private var text: String {
        guard let dafontListing else { return plan.explanation }
        let lead = plan.summary.isEmpty ? "" : "\(plan.summary). "
        if DafontMapping.listing(for: plan) == nil {
            return lead + "No matching Dafont list, so the current one is unchanged."
        }
        return lead + "Showing \(dafontListing.title)."
    }
}

/// "✨ Describe" button with a popover for natural-language search.
struct SmartSearchButton: View {
    let catalog: [FontItem]
    let apply: (SearchPlan) -> Void

    @State private var isPresented = false
    @State private var text = ""
    @State private var running = false
    @State private var status = SmartSearch.status

    private let examples = [
        "Elegant serif with italics for a wedding invite",
        "Chunky monospace for code",
        "Condensed sans for posters",
        "Spooky Halloween display font",
    ]

    var body: some View {
        Button {
            status = SmartSearch.status
            isPresented.toggle()
        } label: {
            Label("Describe", systemImage: "sparkles")
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .help("Describe what you want and let Typeshelf set the filters")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) { panel }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Describe what you want", systemImage: "sparkles")
                .font(.headline)
            TextField("e.g. friendly rounded sans for a kids’ app", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...4)
                .onSubmit(run)
                .disabled(running)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(examples, id: \.self) { example in
                    Button {
                        text = example
                        run()
                    } label: {
                        Text(example).font(.caption)
                    }
                    .buttonStyle(.link)
                    .disabled(running)
                }
            }
            Divider()
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: status.usesAppleIntelligence ? "sparkles" : "info.circle")
                    .foregroundStyle(status.usesAppleIntelligence ? AnyShapeStyle(Color.purple) : AnyShapeStyle(.secondary))
                Text(status.note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if running { ProgressView().controlSize(.small) }
                Button("Find Fonts", action: run)
                    .keyboardShortcut(.defaultAction)
                    .disabled(running || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .frame(width: 360)
    }

    private func run() {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !running else { return }
        running = true
        Task {
            let plan = await SmartSearch.plan(for: query, catalog: catalog)
            running = false
            apply(plan)
            isPresented = false
        }
    }
}

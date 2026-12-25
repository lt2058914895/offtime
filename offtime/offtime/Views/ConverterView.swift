import SwiftUI
import SwiftData

struct ConverterView: View {
    @StateObject private var viewModel = ConverterViewModel()
    @EnvironmentObject private var appEnvironment: AppEnvironment
    @EnvironmentObject private var cityDataCoordinator: CityDataCoordinator
    @State private var path = NavigationPath()
    @State private var showDatePicker = false
    @State private var showTimePicker = false
    @State private var showCitySelector = false
    @State private var isSelectingSource = true
    @ScaledMetric(relativeTo: .body) private var flowIndicatorSize: CGFloat = 44
    private let embedsNavigationStack: Bool
    private let prefill: ConverterPrefill?
    @State private var appliedPrefillID: UUID?

    init(
        embedsNavigationStack: Bool = true,
        prefill: ConverterPrefill? = nil
    ) {
        self.embedsNavigationStack = embedsNavigationStack
        self.prefill = prefill
    }

    private var currentCityModel: CityModel? {
        let location = appEnvironment.settings.currentLocation
        let timezoneId = location.timezoneId
        let names: (name: String, en: String)
        switch location {
        case .systemTimezone:
            let name = CurrentLocation.systemTimezoneName(for: timezoneId)
            names = (name, name)
        case .city(let name, let en, _):
            names = (name, en)
        }

        if let matchedCity = viewModel.availableCities.first(where: { city in
            guard city.timezoneId == timezoneId else { return false }
            return CityIdentity.key(cityEn: city.cityEn, timezoneId: city.timezoneId)
                == CityIdentity.key(cityEn: names.en, timezoneId: timezoneId)
        }) {
            return matchedCity
        }
        return CityModel(
            cityName: names.name,
            cityEn: names.en,
            timezoneId: timezoneId
        )
    }

    var body: some View {
        if embedsNavigationStack {
            NavigationStack(path: $path) {
                converterRoot
            }
        } else {
            converterRoot
        }
    }

    private var converterRoot: some View {
        AppAdaptiveWidth { widthClass in
            converterContent(widthClass: widthClass)
        }
    }

    private func converterContent(widthClass: AppWidthClass) -> some View {
        let horizontalPadding: CGFloat = widthClass.isRegularOrWide ? 24 : 16
        let phoneContentMaxWidth: CGFloat = widthClass.isWide ? 1040 : 720
        let phonePageMaxWidth =
            phoneContentMaxWidth + horizontalPadding * 2

        return ScrollView {
            VStack(spacing: 16) {
                sourceCard
                flowIndicator
                targetCard
            }
            .padding(.vertical, 20)
            .appCentered(
                maxWidth: AppPageWidth.content,
                iphoneMaxWidth: phonePageMaxWidth,
                horizontalPadding: horizontalPadding
            )
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(String(localized: "tab.converter"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            AppToolbarItem(placement: .navigationBarTrailing) {
                AppNavigationShareLink(
                    item: conversionShareText,
                    accessibilityLabel: String(localized: "converter.share.result"),
                    isEnabled: viewModel.sourceCity != nil && !viewModel.results.isEmpty
                )
            }
        }
        .onChange(of: appEnvironment.settings.use24Hour) { _, newValue in
            viewModel.use24Hour = newValue
        }
        .onAppear {
            viewModel.use24Hour = appEnvironment.settings.use24Hour
            viewModel.restoreSavedCities(currentCity: currentCityModel)
            applyPrefillIfNeeded()
        }
        .task {
            await cityDataCoordinator.loadIfNeeded()
            viewModel.loadCitiesIfNeeded(from: cityDataCoordinator.cities)
        }
        .onChange(of: appEnvironment.settings.currentLocation) { _, _ in
            viewModel.applyDefaultSource(currentCity: currentCityModel)
        }
        .onChange(of: prefill) { _, _ in
            applyPrefillIfNeeded()
        }
        .onChange(of: appEnvironment.citiesRevision) { _, newValue in
            viewModel.loadCities(from: cityDataCoordinator.cities)
        }
        .toast(message: $viewModel.errorMessage)
    }

    private var sourceCard: some View {
        CardView {
            VStack(spacing: 12) {
                cityButton(
                    title: String(localized: "converter.source.city"),
                    city: viewModel.sourceCity,
                    action: {
                        isSelectingSource = true
                        showCitySelector = true
                    }
                )

                datePickerRow
            }
        }
        .sheet(isPresented: $showDatePicker) {
            NavigationStack {
                VStack(spacing: 20) {
                    DatePicker(
                        "",
                        selection: $viewModel.sourceDate,
                        displayedComponents: .date
                    )
                    .datePickerStyle(.graphical)
                    .labelsHidden()

                    Spacer()
                }
                .padding(.vertical, 16)
                .appCentered(
                    maxWidth: AppPageWidth.content,
                    iphoneMaxWidth: 560,
                    horizontalPadding: 16
                )
                .frame(maxHeight: .infinity)
                .navigationTitle(String(localized: "converter.select.date"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    AppToolbarItem(placement: .confirmationAction) {
                        AppNavigationTextButton(title: String(localized: "common.done")) {
                            showDatePicker = false
                        }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showTimePicker) {
            NavigationStack {
                ConverterTimePickerSheet(
                    sourceDate: $viewModel.sourceDate,
                    onDone: {
                        showTimePicker = false
                    }
                )
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showCitySelector) {
            NavigationStack {
                CitySelectorView(
                    onCitySelected: { city in
                        let model = CityModel(
                            cityName: city.cityName,
                            cityEn: city.cityEn,
                            timezoneId: city.timezoneId,
                            country: city.country
                        )
                        selectConverterCity(model)
                    },
                    savedCities: cityDataCoordinator.cities,
                    onSavedCitySelected: { city in
                        selectConverterCity(city.makeModel())
                    }
                )
                .appCentered(
                    maxWidth: AppPageWidth.content,
                    iphoneMaxWidth: 760
                )
            }
        }
    }

    private func selectConverterCity(_ city: CityModel) {
        if isSelectingSource {
            viewModel.setSource(city)
        } else {
            viewModel.addTarget(city)
        }
        showCitySelector = false
    }

    private var flowIndicator: some View {
        Button {
            viewModel.swapSourceWithFirstTarget()
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.body.weight(.semibold))
                .foregroundColor(Color(.systemGray2))
                .frame(width: flowIndicatorSize, height: flowIndicatorSize)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(Circle())
                .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
                .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "converter.swap.cities"))
    }

    private var targetCard: some View {
        CardView {
            VStack(spacing: 12) {
                HStack(alignment: .center, spacing: 4) {
                    Text(String(localized: "converter.target.city"))
                        .font(.body.weight(.semibold))
                        .foregroundColor(Color(.systemGray2))
                    Text("(\(String(localized: "converter.target.hint")))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button {
                        isSelectingSource = false
                        showCitySelector = true
                    } label: {
                        Label(String(localized: "converter.add.target"), systemImage: "plus.circle.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                }

                if viewModel.results.isEmpty {
                    Text(String(localized: "converter.select.city.hint"))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 12)
                } else {
                    VStack(spacing: 8) {
                        ForEach(viewModel.results) { result in
                            targetResultRow(result)
                            if result.id != viewModel.results.last?.id {
                                Divider()
                            }
                        }
                    }
                }
            }
        }
    }

    private func targetResultRow(_ result: ConvertedTimeResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .top, spacing: 4) {
                            Text(CityDisplay.primaryName(
                                cityName: result.cityName,
                                cityEn: result.cityEn,
                                customName: result.customName
                            ))
                                .font(.body.weight(.semibold))
                                .lineLimit(nil)
                                .fixedSize(horizontal: false, vertical: true)
                            if CityDisplay.normalizedCustomName(result.customName) == nil,
                               let secondary = CityDisplay.secondaryName(
                                   cityName: result.cityName,
                                   cityEn: result.cityEn,
                                   customName: result.customName
                               ) {
                                Text(secondary)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            if let dstText = result.dstText {
                                Text(dstText)
                                    .font(.caption2)
                                    .padding(.horizontal, 3)
                                    .padding(.vertical, 2)
                                    .background(Color.blue.opacity(0.15))
                                    .foregroundColor(.blue)
                                    .cornerRadius(3)
                            }
                        }

                        if let secondary = CityDisplay.secondaryName(
                            cityName: result.cityName,
                            cityEn: result.cityEn,
                            customName: result.customName
                        ), CityDisplay.normalizedCustomName(result.customName) != nil {
                            Text(secondary)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        HStack(spacing: 6) {
                            Text(result.countryFlag)
                                .font(.system(size: 13))
                            if !result.countryName.isEmpty {
                                Text(result.countryName)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            Text("·")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text(result.utcText)
                                .font(.caption2.weight(.medium))
                                .foregroundColor(.secondary)
                                .monospacedDigit()
                            Text("·")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text(String(localized: "clock.time.difference"))
                                .font(.caption2.weight(.medium))
                                .foregroundColor(.secondary)
                            Text(result.differenceText)
                                .font(.footnote.weight(.bold))
                                .monospacedDigit()
                                .foregroundColor(timeDifferenceColor(result.differenceText))
                        }
                    }

                    Spacer(minLength: 8)

                    Button {
                        viewModel.removeTarget(id: result.id)
                    } label: {
                        Image(systemName: "minus.circle")
                            .font(.title3)
                            .foregroundColor(.secondary)
                            .frame(minWidth: 32, minHeight: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "converter.remove.target"))
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 12) {
                targetMetadata(result)

                Spacer()

                HStack(alignment: .center, spacing: 5) {
                    DayNightTimeBadge(
                        time: result.timeText,
                        isDaytime: result.isDaytime,
                        font: .title3.weight(.semibold)
                    )
                }
            }
        }
        .padding(10)
    }

    @ViewBuilder
    private func targetMetadata(_ result: ConvertedTimeResult) -> some View {
        Text(result.dateText)
            .font(.subheadline.weight(.bold))
            .monospacedDigit()
            .foregroundColor(.secondary)
        Text(result.weekdayText)
            .font(.subheadline.weight(.bold))
            .foregroundColor(.secondary)
    }

    private func timeDifferenceColor(_ offset: String) -> Color {
        if offset == "0h" { return .secondary }
        return offset.hasPrefix("+") ? .green : .red
    }

    private func cityButton(title: String, city: CityModel?, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.body)
                .fontWeight(.semibold)
                .foregroundColor(Color(.systemGray2))

            Button(action: action) {
                HStack(alignment: .center) {
                    if let city {
                        if CityDisplay.normalizedCustomName(city.customName) != nil {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(CityDisplay.primaryName(
                                    cityName: city.cityName,
                                    cityEn: city.cityEn,
                                    customName: city.customName
                                ))
                                    .font(.headline)
                                    .foregroundColor(Color(.label))
                                    .lineLimit(nil)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let secondary = CityDisplay.secondaryName(
                                    cityName: city.cityName,
                                    cityEn: city.cityEn,
                                    customName: city.customName
                                ) {
                                    Text(secondary)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        } else if let secondary = CityDisplay.secondaryName(
                            cityName: city.cityName,
                            cityEn: city.cityEn,
                            customName: city.customName
                        ) {
                            Text("\(CityDisplay.primaryName(cityName: city.cityName, cityEn: city.cityEn)) (\(secondary))")
                                .font(.headline)
                                .foregroundColor(Color(.label))
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text(CityDisplay.primaryName(cityName: city.cityName, cityEn: city.cityEn))
                                .font(.headline)
                                .foregroundColor(Color(.label))
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Text(String(localized: "converter.select.city"))
                            .font(.headline)
                            .foregroundColor(Color(.systemGray4))
                    }

                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.body)
                        .foregroundColor(Color(.systemGray4))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color(.systemGray5))
                .cornerRadius(8)
            }
        }
    }

    private static let sourceDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = DateDisplayFormat.yearMonthDay
        return formatter
    }()

    private static let sourceTimeFormatter24: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let sourceTimeFormatter12: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter
    }()

    private var sourceTimeFormatter: DateFormatter {
        viewModel.use24Hour ? Self.sourceTimeFormatter24 : Self.sourceTimeFormatter12
    }

    private var conversionShareText: String {
        guard let sourceCity = viewModel.sourceCity else { return "" }
        let sourceName = CityDisplay.primaryName(
            cityName: sourceCity.cityName,
            cityEn: sourceCity.cityEn,
            customName: sourceCity.customName
        )
        let sourceTime = sourceTimeFormatter.string(from: viewModel.sourceDate)
        return ConverterShareTextBuilder.make(
            sourceName: sourceName,
            sourceDate: viewModel.sourceDate,
            sourceTime: sourceTime,
            sourceTimezone: .current,
            results: viewModel.results
        )
    }

    private var datePickerRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center) {
                    datePickerLabel
                    Spacer()
                    currentTimeButton
                }
                VStack(alignment: .leading, spacing: 4) {
                    datePickerLabel
                    currentTimeButton
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    dateButton
                    timeButton
                }
                VStack(spacing: 12) {
                    dateButton
                    timeButton
                }
            }
        }
    }

    private var datePickerLabel: some View {
        Text(String(localized: "converter.datetime"))
            .font(.subheadline)
            .fontWeight(.medium)
            .foregroundColor(Color(.systemGray3))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    private var currentTimeButton: some View {
        Button(action: {
            viewModel.sourceDate = viewModel.currentSourceCityDate()
        }) {
            HStack(spacing: 4) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.caption)
                Text(String(localized: "converter.current.time"))
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundColor(.accentColor)
        }
    }

    private var dateButton: some View {
        Button(action: { showDatePicker = true }) {
            HStack(spacing: 6) {
                Image(systemName: "calendar")
                    .font(.callout)
                    .foregroundColor(Color(.secondaryLabel))
                Text(Self.sourceDateFormatter.string(from: viewModel.sourceDate))
                    .font(.body.weight(.bold))
                    .foregroundColor(Color(.label))
                    .lineLimit(1)
                Text(DateDisplayFormat.weekday(viewModel.sourceDate, timezone: .current))
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(Color(.label))
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(.systemGray5))
        .cornerRadius(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            String(localized: "converter.select.date") + ": "
            + Self.sourceDateFormatter.string(from: viewModel.sourceDate) + " "
            + DateDisplayFormat.weekday(viewModel.sourceDate, timezone: .current)
        )
    }

    private var timeButton: some View {
        Button(action: { showTimePicker = true }) {
            HStack(spacing: 6) {
                Image(systemName: "clock")
                    .font(.callout)
                    .foregroundColor(Color(.secondaryLabel))
                Text(sourceTimeFormatter.string(from: viewModel.sourceDate))
                    .font(.body.weight(.semibold))
                    .foregroundColor(Color(.label))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color(.systemGray5))
            .cornerRadius(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "converter.select.time") + ": " + sourceTimeFormatter.string(from: viewModel.sourceDate))
    }

    private func applyPrefillIfNeeded() {
        guard let prefill, appliedPrefillID != prefill.id else { return }
        appliedPrefillID = prefill.id
        viewModel.applyPrefill(
            sourceTimezoneId: prefill.sourceTimezoneId,
            targetTimezoneId: prefill.targetTimezoneId,
            date: prefill.date
        )
    }
}

private struct CardView<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground))
            .cornerRadius(16)
            .shadow(color: Color.black.opacity(0.03), radius: 4)
    }
}

private struct ConverterTimePickerSheet: View {
    @Binding var sourceDate: Date
    let onDone: () -> Void

    private var selectedHour: Int {
        Calendar.current.component(.hour, from: sourceDate)
    }

    private var selectedMinute: Int {
        Calendar.current.component(.minute, from: sourceDate)
    }

    private var hourOptions: [Int] {
        Array(0...23)
    }

    private var minuteOptions: [Int] {
        var options = stride(from: 0, through: 55, by: 5).map { $0 }
        if !options.contains(selectedMinute) {
            options.append(selectedMinute)
            options.sort()
        }
        return options
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ConverterTimePickerSection(title: String(localized: "converter.hour")) {
                    ConverterTimeGrid(options: hourOptions) { hour in
                        updateTime(hour: hour, minute: selectedMinute)
                    } isSelected: { option in
                        option == selectedHour
                    }
                }

                ConverterTimePickerSection(title: String(localized: "converter.minute")) {
                    ConverterTimeGrid(options: minuteOptions) { minute in
                        updateTime(hour: selectedHour, minute: minute)
                    } isSelected: { option in
                        option == selectedMinute
                    }
                }
            }
            .padding(.vertical, 16)
            .appCentered(
                maxWidth: AppPageWidth.content,
                iphoneMaxWidth: 640,
                horizontalPadding: 16
            )
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(String(localized: "converter.select.time"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            AppToolbarItem(placement: .confirmationAction) {
                AppNavigationTextButton(title: String(localized: "common.done"), action: onDone)
            }
        }
    }

    private func updateTime(hour: Int, minute: Int) {
        var components = Calendar.current.dateComponents(
            [.year, .month, .day],
            from: sourceDate
        )
        components.hour = hour
        components.minute = minute
        sourceDate = Calendar.current.date(from: components) ?? sourceDate
    }
}

private struct ConverterTimePickerSection<Content: View>: View {
    let title: String
    let content: Content

    init(
        title: String,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundColor(.secondary)

            content
        }
    }
}

private struct ConverterTimeGrid: View {
    let options: [Int]
    let onSelect: (Int) -> Void
    let isSelected: (Int) -> Bool

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: 52), spacing: 8)]
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(options, id: \.self) { option in
                Button {
                    onSelect(option)
                } label: {
                    Text(String(format: "%02d", option))
                        .font(.subheadline.weight(isSelected(option) ? .bold : .medium))
                        .monospacedDigit()
                        .foregroundColor(isSelected(option) ? .accentColor : .primary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(
                            isSelected(option)
                            ? Color.accentColor.opacity(0.15)
                            : Color(.systemGray5)
                        )
                        .cornerRadius(8)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct ConverterView_Previews: PreviewProvider {
    static var previews: some View {
        ConverterView()
            .environmentObject(AppEnvironment())
            .environmentObject(CityDataCoordinator())
    }
}

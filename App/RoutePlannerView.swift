import SwiftUI
import MapKit

/// شاشة مخطط المسار: خريطة علوية لاختيار نقطتي A/B (نقر أو من المفضلة)،
/// وتحتها النموذج: السرعة، سلوك الحركة (مستقيم/طريق Apple Maps)، زمن تقديري،
/// وزر «بدء تشغيل المسار». أثناء التشغيل يظهر التقدم تحت النموذج، وإغلاق الشاشة
/// لا يوقف التشغيل — المحرك في النفق يستمر بقراءة App Group.
struct RoutePlannerView: View {
    /// يبدأ جلسة التزييف عند نقطة (نفس مسار ورقة الموقع في الخريطة).
    var onApplyLocation: (String, CLLocationCoordinate2D) -> Void
    /// يوقف التزييف.
    var onStop: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var pointA: CLLocationCoordinate2D? = nil
    @State private var pointB: CLLocationCoordinate2D? = nil
    @State private var nextPoint: PointSlot = .a
    @State private var speedKmh: Double = 60
    @State private var behavior: RouteBehavior = .straight
    @State private var isPlaying = false
    @State private var startedAt: Date? = nil
    @State private var waypoints: [CLLocationCoordinate2D] = [] // من خط Apple Maps (أو A/B)
    @State private var routeFetching = false
    @State private var errorMessage: String? = nil
    @State private var favorites: [SavedLocation] = []
    @State private var savedRoutes: [SavedRoute] = SavedRouteStore.load()
    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var showSaveRouteAlert = false
    @State private var routeNameText = ""
    @State private var renamingRoute: SavedRoute? = nil

    enum PointSlot { case a, b }
    enum RouteBehavior: String, CaseIterable, Identifiable {
        case straight
        case appleMaps
        var id: String { rawValue }
    }

    private let sharedDefaults = UserDefaults(suiteName: "group.dev.duti.location-spoofer")

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    savedRoutesRow
                    plannerMap
                    formSection
                    if isPlaying {
                        progressSection
                    }
                }
                .padding(.bottom, 24)
            }
            .navigationTitle("Route planner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear(perform: restoreState)
        .alert("Save route", isPresented: $showSaveRouteAlert) {
            TextField("Route name", text: $routeNameText)
            Button("Save") { commitSaveRoute() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("The current points, speed and road path are stored under this name.")
        }
        .alert("Rename route", isPresented: Binding(
            get: { renamingRoute != nil },
            set: { if !$0 { renamingRoute = nil } }
        )) {
            TextField("Route name", text: $routeNameText)
            Button("Save") { commitRename() }
            Button("Cancel", role: .cancel) { }
        }
        .alert("Route error", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) { } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - المسارات المحفوظة

    /// شريط المسارات المحفوظة أعلى الشاشة: نقر يستعيد النقاط والسرعة فورًا،
    /// وضغط مطوّل يعيد التسمية أو يحذف. وشريط حفظ التكوين الحالي في آخر الصف.
    private var savedRoutesRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(savedRoutes) { route in
                    Button(action: { restoreRoute(route) }) {
                        HStack(spacing: 6) {
                            Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                                .font(.caption2)
                            Text(route.name)
                                .font(.caption)
                                .fontWeight(.semibold)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.accentColor.opacity(0.12))
                        .foregroundColor(.accentColor)
                        .cornerRadius(10)
                    }
                    .contextMenu {
                        Button(action: {
                            renamingRoute = route
                            routeNameText = route.name
                        }) {
                            Label("Rename", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            SavedRouteStore.remove(route)
                            savedRoutes = SavedRouteStore.load()
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
                Button(action: {
                    guard pointA != nil, pointB != nil else { return }
                    routeNameText = ""
                    showSaveRouteAlert = true
                }) {
                    HStack(spacing: 6) {
                        Image(systemName: "bookmark.fill")
                            .font(.caption2)
                        Text("Save route")
                            .font(.caption)
                            .fontWeight(.semibold)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.yellow.opacity(0.15))
                    .foregroundColor(.primary)
                    .cornerRadius(10)
                }
                .disabled(pointA == nil || pointB == nil)
            }
            .padding(.horizontal, 12)
        }
    }

    private func commitSaveRoute() {
        let name = routeNameText.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let a = pointA, let b = pointB else { return }
        let route = SavedRoute(
            name: name,
            latA: a.latitude,
            lonA: a.longitude,
            latB: b.latitude,
            lonB: b.longitude,
            speedKmh: speedKmh,
            waypoints: waypoints.map { [$0.latitude, $0.longitude] }
        )
        SavedRouteStore.add(route)
        savedRoutes = SavedRouteStore.load()
    }

    private func commitRename() {
        let name = routeNameText.trimmingCharacters(in: .whitespaces)
        guard let route = renamingRoute, !name.isEmpty else { return }
        SavedRouteStore.rename(route, to: name)
        savedRoutes = SavedRouteStore.load()
    }

    /// استعادة مسار محفوظ: النقاط والسرعة وسلوك الحركة ونقاط الطريق — جاهز للبدء.
    private func restoreRoute(_ route: SavedRoute) {
        pointA = CLLocationCoordinate2D(latitude: route.latA, longitude: route.lonA)
        pointB = CLLocationCoordinate2D(latitude: route.latB, longitude: route.lonB)
        speedKmh = route.speedKmh
        waypoints = route.waypoints.compactMap { pair in
            pair.count == 2 ? CLLocationCoordinate2D(latitude: pair[0], longitude: pair[1]) : nil
        }
        behavior = waypoints.count >= 2 ? .appleMaps : .straight
        refreshCamera()
    }

    // MARK: - الخريطة العلوية (≈40% من الشاشة)

    private var plannerMap: some View {
        MapReader { proxy in
            Map(position: $cameraPosition) {
                if let a = pointA {
                    Marker("Point A", systemImage: "a.circle.fill", coordinate: a)
                        .tint(.green)
                }
                if let b = pointB {
                    Marker("Point B", systemImage: "b.circle.fill", coordinate: b)
                        .tint(.red)
                }
                if waypoints.count >= 2 {
                    MapPolyline(coordinates: waypoints)
                        .stroke(.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
                ForEach(favorites) { favorite in
                    Marker(favorite.name, systemImage: "star.fill",
                           coordinate: CLLocationCoordinate2D(latitude: favorite.latitude, longitude: favorite.longitude))
                        .tint(.yellow)
                }
            }
            .mapStyle(.standard(pointsOfInterest: .all))
            .onTapGesture(coordinateSpace: .global) { tapLocation in
                guard !isPlaying, let coordinate = proxy.convert(tapLocation, from: .global) else { return }
                assignTapped(coordinate)
            }
        }
        .frame(height: 320)
        .cornerRadius(12)
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private func assignTapped(_ coordinate: CLLocationCoordinate2D) {
        withAnimation {
            if nextPoint == .a {
                pointA = coordinate
                nextPoint = .b
            } else {
                pointB = coordinate
                nextPoint = .a
            }
            waypoints = []
            refreshCamera()
        }
    }

    private func refreshCamera() {
        var coordinates: [CLLocationCoordinate2D] = []
        if let a = pointA { coordinates.append(a) }
        if let b = pointB { coordinates.append(b) }
        guard coordinates.count == 2 else { return }
        let distance = haversineMeters(coordinates[0], coordinates[1])
        let span = MKCoordinateSpan(
            latitudeDelta: max(distance / 111_000, 0.02) * 1.6,
            longitudeDelta: max(distance / 111_000, 0.02) * 1.6
        )
        cameraPosition = .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(
                latitude: (coordinates[0].latitude + coordinates[1].latitude) / 2,
                longitude: (coordinates[0].longitude + coordinates[1].longitude) / 2
            ),
            span: span
        ))
    }

    // MARK: - النموذج

    private var formSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                pointPicker(slot: .a, color: .green, title: "Point A", coordinate: pointA)
                Image(systemName: "arrow.right")
                    .foregroundColor(.secondary)
                pointPicker(slot: .b, color: .red, title: "Point B", coordinate: pointB)
            }

            Picker("Speed", selection: $speedKmh) {
                ForEach([30.0, 60.0, 90.0, 120.0], id: \.self) { speed in
                    Text("\(Int(speed)) km/h").tag(speed)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: speedKmh) { _, newValue in
                if isPlaying {
                    sharedDefaults?.set(newValue, forKey: "movement_route_speed_kmh")
                    sharedDefaults?.synchronize()
                }
            }

            Picker("Movement behavior", selection: $behavior) {
                Text("Straight line").tag(RouteBehavior.straight)
                Text("Apple Maps route").tag(RouteBehavior.appleMaps)
            }
            .pickerStyle(.segmented)
            .onChange(of: behavior) { _, _ in
                waypoints = []
                if behavior == .appleMaps, pointA != nil, pointB != nil {
                    fetchRoadRoute()
                }
            }

            Text(estimatedTimeText)
                .font(.subheadline)
                .foregroundColor(.secondary)

            if behavior == .appleMaps && routeFetching {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Geocoding the road path…")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Button(action: isPlaying ? stopPlayback : startPlayback) {
                Label {
                    Text(isPlaying ? Text("Stop route playback") : Text("Start route playback"))
                } icon: {
                    Image(systemName: isPlaying ? "stop.circle.fill" : "play.circle.fill")
                }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(isPlaying ? Color.red : Color.accentColor)
                    .foregroundColor(.white)
                    .cornerRadius(12)
            }
            .disabled(!canStart && !isPlaying)
        }
        .padding(.horizontal, 12)
    }

    private var canStart: Bool {
        pointA != nil && pointB != nil && (behavior == .straight || (!routeFetching && waypoints.count >= 2))
    }

    private func pointPicker(slot: PointSlot, color: Color, title: String, coordinate: CLLocationCoordinate2D?) -> some View {
        Menu {
            Menu {
                ForEach(favorites) { favorite in
                    Button(favorite.name) {
                        setSlot(slot, coordinate: CLLocationCoordinate2D(latitude: favorite.latitude, longitude: favorite.longitude))
                    }
                }
            } label: {
                Label("Pick from favorites", systemImage: "star")
            }
            Button(L10nTr("Use map tap")) {
                nextPoint = slot
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: coordinate != nil ? "\(title.suffix(1).lowercased()).circle.fill" : "\(title.suffix(1)).circle")
                    .foregroundColor(coordinate != nil ? color : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(coordinate != nil
                            ? String(format: "%.4f, %.4f", coordinate!.latitude, coordinate!.longitude)
                            : L10nTr("Not set"))
                        .font(.caption2)
                        .fontWeight(.semibold)
                }
                Spacer()
            }
            .padding(10)
            .background(color.opacity(0.10))
            .cornerRadius(10)
        }
    }

    private func setSlot(_ slot: PointSlot, coordinate: CLLocationCoordinate2D) {
        if slot == .a { pointA = coordinate } else { pointB = coordinate }
        waypoints = []
        refreshCamera()
        if behavior == .appleMaps, pointA != nil, pointB != nil {
            fetchRoadRoute()
        }
    }

    // MARK: - زمن تقديري

    private var estimatedTimeText: String {
        guard let a = pointA, let b = pointB else {
            return L10nTr("Set point A and point B on the map to estimate travel time.")
        }
        let distanceMeters: Double
        if behavior == .appleMaps, waypoints.count >= 2 {
            distanceMeters = polylineLength(waypoints)
        } else {
            distanceMeters = haversineMeters(a, b)
        }
        guard distanceMeters > 0 else { return "—" }
        let minutes = max(1, Int(distanceMeters / (speedKmh / 3.6) / 60))
        return L10nTr("Estimated travel time") + ": "
            + String(L10nTr("%d min").replacingOccurrences(of: "%d", with: "\(minutes)"))
            + " · " + distanceText(distanceMeters)
    }

    private func distanceText(_ meters: Double) -> String {
        if meters < 1000 {
            return String(L10nTr("%d m").replacingOccurrences(of: "%d", with: "\(Int(meters))"))
        }
        let km = meters / 1000
        let oneDecimal = Int((km * 10).rounded()) 
        let whole = oneDecimal / 10
        let frac = oneDecimal % 10
        return String(L10nTr("%.1f km").replacingOccurrences(of: "%.1f", with: "\(whole).\(frac)"))
    }

    // MARK: - خط الطريق من Apple Maps

    private func fetchRoadRoute() {
        guard let a = pointA, let b = pointB else { return }
        routeFetching = true
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: a))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: b))
        request.transportType = .automobile
        MKDirections(request: request).calculate { response, _ in
            DispatchQueue.main.async {
                routeFetching = false
                if let route = response?.routes.first {
                    var points = coordinates(of: route.polyline)
                    // تقليم: حد 120 نقطة بأخذ عينات متساوية (محرك النفق يتبعها بالسرعة)
                    if points.count > 120 {
                        var sampled: [CLLocationCoordinate2D] = []
                        let step = Double(points.count - 1) / 119.0
                        for i in 0..<120 { sampled.append(points[Int((Double(i) * step).rounded())]) }
                        sampled.append(points[points.count - 1])
                        points = sampled
                    }
                    waypoints = points
                } else {
                    errorMessage = L10nTr("Could not geocode a road path between the two points — the straight line will be used instead.")
                    behavior = .straight
                }
            }
        }
    }

    private func coordinates(of polyline: MKPolyline) -> [CLLocationCoordinate2D] {
        var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: polyline.pointCount)
        polyline.getCoordinates(&coords, range: NSRange(location: 0, length: polyline.pointCount))
        return coords
    }

    private func polylineLength(_ points: [CLLocationCoordinate2D]) -> Double {
        var total = 0.0
        for i in 0..<(points.count - 1) {
            total += haversineMeters(points[i], points[i + 1])
        }
        return total
    }

    // MARK: - بدء/إيقاف التشغيل

    private func startPlayback() {
        guard let a = pointA, let b = pointB else { return }
        // تكوين App Group: نقاط وسرعة ونمط 3 (يقرأه محرك الحركة في النفق كل نبضة)
        sharedDefaults?.set(a.latitude, forKey: "movement_route_lat1")
        sharedDefaults?.set(a.longitude, forKey: "movement_route_lon1")
        sharedDefaults?.set(b.latitude, forKey: "movement_route_lat2")
        sharedDefaults?.set(b.longitude, forKey: "movement_route_lon2")
        sharedDefaults?.set(speedKmh, forKey: "movement_route_speed_kmh")
        sharedDefaults?.set(waypointsString, forKey: "movement_route_waypoints")
        sharedDefaults?.set(3, forKey: "movement_mode")
        sharedDefaults?.synchronize()

        startedAt = Date()
        UserDefaults.standard.set(Date(), forKey: "routePlaybackStartedAt")
        isPlaying = true
        onApplyLocation("Route \(distanceText(haversineMeters(a, b)))", a)
    }

    private var waypointsString: String {
        waypoints.count >= 2
            ? waypoints.map { String(format: "%.6f,%.6f", $0.latitude, $0.longitude) }.joined(separator: ";")
            : "" // فارغ = مسار مستقيم بين A/B لدى النفق
    }

    private func stopPlayback() {
        // نمط 0 يوقف نبضات محرك النفق فورًا، وإيقاف الجلسة يعيد الموقع الحقيقي
        sharedDefaults?.set(0, forKey: "movement_mode")
        sharedDefaults?.synchronize()
        UserDefaults.standard.removeObject(forKey: "routePlaybackStartedAt")
        startedAt = nil
        isPlaying = false
        onStop()
    }

    // MARK: - استرجاع الحالة بعد إغلاق الشاشة (التشغيل يستمر في النفق)

    private func restoreState() {
        if let data = UserDefaults.standard.data(forKey: "savedLocations"),
           let decoded = try? JSONDecoder().decode([SavedLocation].self, from: data) {
            favorites = decoded
        }
        savedRoutes = SavedRouteStore.load()
        let mode = sharedDefaults?.integer(forKey: "movement_mode") ?? 0
        if mode == 3,
           let lat1 = sharedDefaults?.object(forKey: "movement_route_lat1") as? Double,
           let lon1 = sharedDefaults?.object(forKey: "movement_route_lon1") as? Double,
           let lat2 = sharedDefaults?.object(forKey: "movement_route_lat2") as? Double,
           let lon2 = sharedDefaults?.object(forKey: "movement_route_lon2") as? Double {
            pointA = CLLocationCoordinate2D(latitude: lat1, longitude: lon1)
            pointB = CLLocationCoordinate2D(latitude: lat2, longitude: lon2)
            if let raw = sharedDefaults?.string(forKey: "movement_route_waypoints"), !raw.isEmpty {
                waypoints = raw.split(separator: ";").compactMap { pair -> CLLocationCoordinate2D? in
                    let parts = pair.split(separator: ",")
                    guard parts.count == 2, let lat = Double(parts[0]), let lon = Double(parts[1]) else { return nil }
                    return CLLocationCoordinate2D(latitude: lat, longitude: lon)
                }
                behavior = .appleMaps
            } else {
                behavior = .straight
            }
            speedKmh = sharedDefaults?.double(forKey: "movement_route_speed_kmh") ?? 60
            if speedKmh == 0 { speedKmh = 60 }
            // التشغيل يبقى نشطًا إذا كانت الجلسة مفتوحة (spoofingState يديره الخريطة؛
            // هنا يكفي أن النمط 3 مع نقاط محفوظة يعني أن المحرك يعمل)
            startedAt = UserDefaults.standard.object(forKey: "routePlaybackStartedAt") as? Date
            isPlaying = startedAt != nil
            refreshCamera()
        }
    }

    // MARK: - التقدم أثناء التشغيل

    private var progressSection: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let distanceCovered = startedAt.map {
                (context.date.timeIntervalSince($0)) * (speedKmh / 3.6)
            } ?? 0
            let path: [CLLocationCoordinate2D] = waypoints.count >= 2 ? waypoints : compactEnds
            let total = path.count >= 2 ? polylineLength(path) : 0
            var p = distanceCovered
            if total > 0 {
                p = distanceCovered.truncatingRemainder(dividingBy: total * 2)
                if p > total { p = total * 2 - p }
            }
            let segmentIndex = currentSegment(path: path, at: p)
            VStack(alignment: .leading, spacing: 6) {
                Text("Route playback running")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundColor(.green)
                HStack {
                    Text(L10nTr("Distance covered") + ": " + distanceText(min(p, total > 0 ? total : p)))
                        .font(.caption)
                    Spacer()
                    Text(L10nTr("Segment") + " " + "\(segmentIndex + 1) / \(max(path.count - 1, 1))")
                        .font(.caption)
                }
                .foregroundColor(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.green.opacity(0.08))
            .cornerRadius(10)
            .padding(.horizontal, 12)
        }
    }

    private var compactEnds: [CLLocationCoordinate2D] {
        var ends: [CLLocationCoordinate2D] = []
        if let a = pointA { ends.append(a) }
        if let b = pointB { ends.append(b) }
        return ends
    }

    private func currentSegment(path: [CLLocationCoordinate2D], at distance: Double) -> Int {
        guard path.count >= 2 else { return 0 }
        var cumulative = 0.0
        for i in 0..<(path.count - 1) {
            cumulative += haversineMeters(path[i], path[i + 1])
            if distance <= cumulative { return i }
        }
        return path.count - 2
    }

    private func haversineMeters(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let r = 6_371_000.0
        let dLat = (b.latitude - a.latitude) * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2)
            + cos(a.latitude * .pi / 180) * cos(b.latitude * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return r * 2 * atan2(sqrt(h), sqrt(1 - h))
    }
}

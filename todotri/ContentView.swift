//
//  ContentView.swift
//  todotri
//
//  Created by 16 on 2026/4/2.
//

import SwiftUI
#if canImport(FirebaseFirestore)
import FirebaseFirestore
#endif
#if canImport(FirebaseAuth)
import FirebaseAuth
#endif

// File ini sengaja dipakai sebagai contoh belajar SwiftUI.
// Inti materinya adalah memahami alur data dan memilih property wrapper yang tepat.
// Aturan paling penting:
// - Kalau sebuah view MEMILIKI data, gunakan @State atau @StateObject.
// - Kalau sebuah view HANYA MEMAKAI data milik orang lain, gunakan @Binding atau @ObservedObject.
// - Jadi, keputusan wrapper bukan sekadar hapalan, tetapi ditentukan oleh ownership data.
//
// Cara pikir sederhana untuk menentukannya:
// 1. Siapa yang membuat data?
// 2. Siapa yang menyimpan data itu agar tetap hidup?
// 3. Siapa yang hanya membaca atau mengedit data tersebut?
// Kalau tiga pertanyaan ini dijawab dengan benar, wrapper yang tepat biasanya langsung jelas.

enum TodoPriority: Int, CaseIterable, Identifiable, Codable {
    case low = 0
    case medium = 1
    case high = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }

    var icon: String {
        switch self {
        case .low: return "arrow.down"
        case .medium: return "equal"
        case .high: return "arrow.up"
        }
    }

    var tint: Color {
        switch self {
        case .low: return .blue
        case .medium: return .orange
        case .high: return .red
        }
    }
}

struct TodoItem: Identifiable, Equatable, Codable {
    // id adalah identitas unik untuk setiap item.
    // SwiftUI memakai identitas ini untuk membedakan satu task dengan task lain saat daftar dirender ulang.
    // UUID dipakai agar tiap item hampir pasti berbeda walaupun isi title-nya mirip.
    var id: UUID = UUID()

    // Tiga properti ini menyimpan isi task.
    // Mereka dibuat var karena nilainya memang akan berubah selama aplikasi berjalan.
    var title: String
    var notes: String
    var isDone: Bool
    var priority: TodoPriority = .medium
    var createdAt: Date = .now
    var dueDate: Date? = nil

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case notes
        case isDone
        case priority
        case createdAt
        case dueDate
    }

    init(
        id: UUID = UUID(),
        title: String,
        notes: String,
        isDone: Bool,
        priority: TodoPriority = .medium,
        createdAt: Date = .now,
        dueDate: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.isDone = isDone
        self.priority = priority
        self.createdAt = createdAt
        self.dueDate = dueDate
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decode(String.self, forKey: .title)
        notes = try container.decodeIfPresent(String.self, forKey: .notes) ?? ""
        isDone = try container.decodeIfPresent(Bool.self, forKey: .isDone) ?? false
        priority = try container.decodeIfPresent(TodoPriority.self, forKey: .priority) ?? .medium
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .now
        dueDate = try container.decodeIfPresent(Date.self, forKey: .dueDate)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(notes, forKey: .notes)
        try container.encode(isDone, forKey: .isDone)
        try container.encode(priority, forKey: .priority)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(dueDate, forKey: .dueDate)
    }
}

@MainActor
final class FirebaseAuthManager: NSObject, ObservableObject {
    @Published var user: User?
    @Published var isLoading = true
    @Published var isBusy = false
    @Published var errorMessage: String?

    private var authStateHandle: AuthStateDidChangeListenerHandle?

    override init() {
        super.init()
        authStateHandle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            self?.user = user
            self?.isLoading = false
        }
    }

    deinit {
        if let authStateHandle {
            Auth.auth().removeStateDidChangeListener(authStateHandle)
        }
    }

    func signIn(email: String, password: String) async {
        await authenticate(email: email, password: password, createAccount: false)
    }

    func signUp(email: String, password: String) async {
        await authenticate(email: email, password: password, createAccount: true)
    }

    func signOut() {
        do {
            try Auth.auth().signOut()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func authenticate(email: String, password: String, createAccount: Bool) async {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedEmail.isEmpty, !trimmedPassword.isEmpty else {
            errorMessage = "Email dan password tidak boleh kosong."
            return
        }

        isBusy = true
        defer { isBusy = false }

        do {
            if createAccount {
                try await withCheckedThrowingContinuation { continuation in
                    Auth.auth().createUser(withEmail: trimmedEmail, password: trimmedPassword) { _, error in
                        if let error {
                            continuation.resume(throwing: error)
                        } else {
                            continuation.resume()
                        }
                    }
                }
            } else {
                try await withCheckedThrowingContinuation { continuation in
                    Auth.auth().signIn(withEmail: trimmedEmail, password: trimmedPassword) { _, error in
                        if let error {
                            continuation.resume(throwing: error)
                        } else {
                            continuation.resume()
                        }
                    }
                }
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// TodoStore adalah sumber data utama untuk aplikasi ini.
// Dia menyimpan daftar task dan menjadi tempat semua perubahan dilakukan.
// Karena store ini adalah pemilik data, ia cocok dipasangkan dengan ObservableObject.
// Lalu properti yang berubah diberi @Published supaya view yang mengamati store ikut update otomatis.
@MainActor
final class TodoStore: ObservableObject {
    // @Published memberi tahu SwiftUI bahwa items adalah data dinamis.
    // Setiap perubahan di array ini akan memicu refresh pada view yang mengamati store.
    // Dengan satu sumber data seperti ini, tampilan list, detail, dan statistik tetap sinkron.
    //
    // *ADDED* Metode persist 1: JSON file.
    // *ADDED* Daftar task disimpan ke file JSON di Documents agar data tetap ada setelah aplikasi ditutup.
    //
    // *ADDED* DATA FLOW JSON (gambaran besar):
    // 1) App start -> TodoStore diinisialisasi.
    // 2) init() memanggil loadItemsFromJSON().
    // 3) Jika file ada dan valid, items diisi dari file.
    // 4) UI membaca items terbaru dari store.
    // 5) Saat user menambah/menghapus/mengubah task, items berubah.
    // 6) didSet pada items otomatis memanggil saveItemsToJSON().
    // 7) Data terbaru ditulis ulang ke file JSON.
    //
    // *ADDED* Ringkasnya: source of truth tetap di memori (items),
    // lalu setiap perubahan disinkronkan ke disk (JSON) agar persisten.
    // anjay coba test
    @Published var items: [TodoItem] = [
        TodoItem(title: "Learn SwiftUI", notes: "Focus on parent-child data flow", isDone: false),
        TodoItem(title: "Weekly groceries", notes: "Milk, eggs, fruit", isDone: true)
    ] {
        didSet {
            saveItemsToJSON()
            uploadItemsToCloud()
        }
    }

    private let itemsFileName = "todo-items.json"
    private let firebaseSync = FirebaseTodoSyncService.shared

    private var itemsFileURL: URL {
        // *ADDED* Workflow lokasi file:
        // - Ambil folder Documents aplikasi.
        // - Gabungkan dengan nama file JSON.
        // - Hasil akhirnya menjadi alamat file persist data task.
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
        return documents[0].appendingPathComponent(itemsFileName)
    }

    init() {
        // *ADDED* Saat object store dibuat, kita langsung mencoba restore data lama.
        // Ini membuat user melihat task terakhirnya tanpa perlu aksi tambahan.
        loadItemsFromJSON()

        Task { [weak self] in
            await self?.loadItemsFromCloudIfAvailable()
        }
    }

    func add(
        title: String,
        notes: String = "",
        priority: TodoPriority = .medium,
        dueDate: Date? = nil
    ) {
        // Input di-trim supaya spasi di awal dan akhir tidak dihitung sebagai isi task.
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Item baru ditambahkan di depan daftar agar hasil input langsung terlihat.
        // Perubahan ini cukup dilakukan di store; SwiftUI akan mengurus pembaruan tampilannya.
        items.insert(
            TodoItem(title: trimmed, notes: notes, isDone: false, priority: priority, dueDate: dueDate),
            at: 0
        )
    }

    func remove(at offsets: IndexSet) {
        // Method ini menunjukkan pola standar penghapusan dari array.
        // Walaupun tidak dipakai langsung di UI sekarang, fungsinya tetap relevan untuk memahami source of truth.
        items.remove(atOffsets: offsets)
    }

    func remove(id: UUID) {
        // Penghapusan berdasarkan id lebih aman daripada berdasarkan index,
        // karena index bisa berubah saat filter aktif atau saat data diurutkan ulang.
        items.removeAll { $0.id == id }
    }

    func clearCompleted() {
        items.removeAll { $0.isDone }
    }

    func markAllAsDone() {
        for index in items.indices {
            items[index].isDone = true
        }
    }

    private func saveItemsToJSON() {
        // *ADDED* WORKFLOW SIMPAN JSON:
        // 1) Encode array TodoItem menjadi Data JSON.
        // 2) Tulis Data ke file dengan opsi .atomic.
        // 3) .atomic menulis ke file sementara dulu, lalu replace,
        //    sehingga risiko file korup saat proses write lebih kecil.
        // 4) Jika gagal, aplikasi tetap jalan; hanya proses persist yang gagal.
        do {
            let data = try JSONEncoder().encode(items)
            try data.write(to: itemsFileURL, options: [.atomic])
        } catch {
            // Jika gagal simpan, aplikasi tetap berjalan; data hanya tidak tersimpan.
            print("Failed to save items JSON: \(error)")
        }
    }

    private func loadItemsFromJSON() {
        // *ADDED* WORKFLOW BACA JSON:
        // 1) Coba baca file dari disk.
        // 2) Jika file belum ada (misalnya first launch), langsung return.
        // 3) Jika ada, decode menjadi [TodoItem].
        // 4) Assign ke items agar UI langsung menampilkan data yang dipulihkan.
        // 5) Jika decode gagal (format berubah/rusak), kita log error lalu lanjut pakai data default.
        guard let data = try? Data(contentsOf: itemsFileURL) else { return }
        do {
            items = try JSONDecoder().decode([TodoItem].self, from: data)
        } catch {
            print("Failed to load items JSON: \(error)")
        }
    }

    private func uploadItemsToCloud() {
        let snapshot = items
        Task {
            await firebaseSync.upload(items: snapshot)
        }
    }

    private func loadItemsFromCloudIfAvailable() async {
        guard let remoteItems = await firebaseSync.fetchItems(), !remoteItems.isEmpty else { return }
        items = remoteItems
    }

    func refreshFromCloud() async {
        await loadItemsFromCloudIfAvailable()
    }
}

struct ContentView: View {
    // ContentView menjadi gate utama antara layar autentikasi dan layar todo.
    @StateObject private var auth = FirebaseAuthManager()
    @StateObject private var store = TodoStore()

    var body: some View {
        Group {
            if auth.isLoading {
                AuthLoadingView()
            } else if auth.user != nil {
                NavigationStack {
                    TodoListView()
                        .environmentObject(store)
                        .environmentObject(auth)
                }
            } else {
                AuthView()
                    .environmentObject(auth)
            }
        }
        .onChange(of: auth.user?.uid) { newValue in
            guard newValue != nil else { return }
            Task {
                await store.refreshFromCloud()
            }
        }
    }
}

struct TodoListView: View {
    enum TaskFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case open = "Active"
        case done = "Completed"

        var id: String { rawValue }
    }

    enum TaskSort: String, CaseIterable, Identifiable {
        case newest = "Newest"
        case oldest = "Oldest"
        case priority = "Priority"
        case dueDate = "Due Date"

        var id: String { rawValue }
    }

    // @EnvironmentObject dipakai karena TodoListView tidak memiliki store sendiri.
    // View ini hanya memakai data yang sudah disediakan oleh parent view.
    // Ini contoh "use the data, do not own the data".
    // Keuntungan pendekatan ini adalah parent tetap jadi sumber kebenaran tunggal,
    // sementara child bisa membaca data yang sama tanpa dibuatkan salinan baru.
    @EnvironmentObject var store: TodoStore
    @EnvironmentObject var auth: FirebaseAuthManager

    // Filter yang dipilih juga state lokal, karena hanya memengaruhi tampilan di view ini.
    // Saat nilai ini berubah, daftar yang tampil ikut berganti tanpa mengubah isi data aslinya.
    @State private var selectedFilter: TaskFilter = .all
    @State private var selectedSort: TaskSort = .newest
    @State private var searchText: String = ""
    @State private var isShowingCreateSheet: Bool = false

    // *ADDED* Metode persist 2: UserDefaults.
    // *ADDED* Filter terakhir yang dipilih disimpan sebagai preferensi kecil.
    // *ADDED* UserDefaults cocok untuk data sederhana seperti ini.
    //
    // *ADDED* DATA FLOW USERDEFAULTS (gambaran besar):
    // 1) View tampil -> loadFilterFromDefaults() dijalankan.
    // 2) App membaca string filter terakhir dari UserDefaults.
    // 3) Jika valid, selectedFilter dipulihkan.
    // 4) User mengubah filter di Picker.
    // 5) onChange menangkap perubahan selectedFilter.
    // 6) saveFilterToDefaults() menulis nilai terbaru ke UserDefaults.
    //
    // *ADDED* Ringkasnya: UserDefaults menyimpan preferensi kecil,
    // bukan menyimpan seluruh data task.
    private let selectedFilterKey = "todo.selectedFilter"
    private let selectedSortKey = "todo.selectedSort"

    private var visibleItems: [TodoItem] {
        let base: [TodoItem]
        switch selectedFilter {
        case .all:
            base = store.items
        case .open:
            base = store.items.filter { !$0.isDone }
        case .done:
            base = store.items.filter { $0.isDone }
        }

        let searched = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? base
            : base.filter {
                $0.title.localizedCaseInsensitiveContains(searchText)
                    || $0.notes.localizedCaseInsensitiveContains(searchText)
            }

        switch selectedSort {
        case .newest:
            return searched.sorted { $0.createdAt > $1.createdAt }
        case .oldest:
            return searched.sorted { $0.createdAt < $1.createdAt }
        case .priority:
            return searched.sorted {
                if $0.priority.rawValue == $1.priority.rawValue {
                    return $0.createdAt > $1.createdAt
                }
                return $0.priority.rawValue > $1.priority.rawValue
            }
        case .dueDate:
            return searched.sorted {
                switch ($0.dueDate, $1.dueDate) {
                case let (lhs?, rhs?):
                    return lhs < rhs
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                case (.none, .none):
                    return $0.createdAt > $1.createdAt
                }
            }
        }
    }

    // Fungsi ini mengubah satu item di array menjadi Binding.
    // Ini penting karena child view membutuhkan akses dua arah ke data item yang sama.
    // Jadi parent tetap pemilik sumber data, tetapi child dapat membaca dan mengubah isi item lewat binding.
    // Jika item dengan id tersebut sudah tidak ada, kita kembalikan nil agar UI tidak memaksa membaca data yang hilang.
    private func binding(for id: UUID) -> Binding<TodoItem>? {
        guard let index = store.items.firstIndex(where: { $0.id == id }) else { return nil }
        return $store.items[index]
    }

    private func loadFilterFromDefaults() {
        // *ADDED* WORKFLOW BACA USERDEFAULTS:
        // 1) Baca raw string berdasarkan key.
        // 2) Jika tidak ada nilai, berarti belum pernah disimpan -> tetap pakai default (.all).
        // 3) Konversi string menjadi enum TaskFilter.
        // 4) Jika konversi sukses, terapkan ke selectedFilter agar tampilan langsung sesuai preferensi terakhir.
        guard let rawValue = UserDefaults.standard.string(forKey: selectedFilterKey) else { return }
        if let savedFilter = TaskFilter(rawValue: rawValue) {
            selectedFilter = savedFilter
        }

        if let rawSort = UserDefaults.standard.string(forKey: selectedSortKey),
           let savedSort = TaskSort(rawValue: rawSort) {
            selectedSort = savedSort
        }
    }

    private func saveFilterToDefaults(_ filter: TaskFilter) {
        // *ADDED* WORKFLOW SIMPAN USERDEFAULTS:
        // 1) Ambil nilai rawValue dari enum filter.
        // 2) Simpan ke UserDefaults dengan key tetap.
        // 3) Pada app launch berikutnya, nilai ini dibaca kembali oleh loadFilterFromDefaults().
        UserDefaults.standard.set(filter.rawValue, forKey: selectedFilterKey)
    }

    private func saveSortToDefaults(_ sort: TaskSort) {
        UserDefaults.standard.set(sort.rawValue, forKey: selectedSortKey)
    }

    var body: some View {
        // ZStack dipakai supaya background dekoratif berada di belakang semua konten.
        // Ini membuat layar terasa seperti satu komposisi utuh, bukan sekadar daftar di atas putih polos.
        ZStack {
            LinearGradient(
                colors: [
                    Color(.systemTeal).opacity(0.2),
                    Color(.systemBlue).opacity(0.14),
                    Color(.systemBackground)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            ScrollView {
                // ScrollView membuat halaman nyaman dipakai ketika task mulai banyak.
                // Isi di dalamnya disusun secara vertikal dengan spacing yang konsisten.
                VStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        // Bagian ini berfungsi sebagai header visual.
                        // Ia memberi konteks, tetapi bukan pusat logika aplikasi.
                        Text("Clean, fast, focused")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                        Text("Manage your daily tasks with a streamlined flow.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(Date.now.formatted(date: .complete, time: .omitted))
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(
                        // Material memberi efek blur/transparan yang lembut.
                        // Efek ini membantu header terlihat menonjol tanpa terasa berat.
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(.ultraThinMaterial)
                    )

                    Button {
                        isShowingCreateSheet = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.blue)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Create a new task")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("Open quick composer with title, notes, priority, and due date")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Image(systemName: "square.and.pencil")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(14)
                    .background(
                        // Card input dibuat terpisah agar area interaktif mudah dibaca.
                        // Shadow membuatnya terasa seperti komponen yang dapat disentuh.
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(.background)
                            .shadow(color: .black.opacity(0.07), radius: 12, x: 0, y: 8)
                    )

                    // Picker ini mengubah cara data ditampilkan, bukan datanya sendiri.
                    // Karena itu ia memakai @State selectedFilter, bukan store.
                    Picker("Filter", selection: $selectedFilter) {
                        ForEach(TaskFilter.allCases) { filter in
                            Text(filter.rawValue).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack(spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                            TextField("Search title or notes", text: $searchText)
                                .textInputAutocapitalization(.never)
                                .disableAutocorrection(true)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.thinMaterial))

                        Menu {
                            Picker("Sort", selection: $selectedSort) {
                                ForEach(TaskSort.allCases) { sort in
                                    Text(sort.rawValue).tag(sort)
                                }
                            }
                        } label: {
                            Label("Sort", systemImage: "arrow.up.arrow.down.circle")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.thinMaterial))
                        }
                    }

                    // Statistik dipisahkan ke view lain supaya tanggung jawab setiap komponen jelas.
                    // TodoListView mengatur alur, sedangkan StatsHeaderView hanya menampilkan ringkasan.
                    StatsHeaderView(store: store)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Task List")
                            .font(.headline)

                        if visibleItems.isEmpty {
                            // Empty state penting supaya pengguna tahu daftar kosong memang karena tidak ada hasil.
                            // Tanpa pesan ini, layar kosong bisa terasa seperti bug.
                            VStack(spacing: 8) {
                                Image(systemName: "tray")
                                    .font(.title2)
                                    .foregroundStyle(.secondary)
                                Text("No tasks available for this filter")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)

                                if !searchText.isEmpty {
                                    Text("Try another keyword or clear search")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 26)
                            .background(
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .fill(.thinMaterial)
                            )
                        }

                        ForEach(visibleItems.map(\.id), id: \.self) { id in
                            if let todoBinding = binding(for: id) {
                                // Binding ini menghubungkan row ke item asli di store.
                                // Artinya, perubahan dari row akan kembali ke sumber data yang sama.
                                HStack(spacing: 10) {
                                    NavigationLink {
                                        // Detail view memakai binding yang sama, jadi data tetap sinkron dengan row.
                                        // Tidak ada salinan baru di layar detail; yang diedit adalah data asli.
                                        TodoDetailView(
                                            todo: todoBinding,
                                            onDelete: {
                                                withAnimation(.easeInOut(duration: 0.2)) {
                                                    store.remove(id: id)
                                                }
                                            }
                                        )
                                    } label: {
                                        TodoRowView(todo: todoBinding)
                                    }
                                    .buttonStyle(.plain)

                                    // Tombol hapus disediakan langsung di row agar aksi cepat tersedia dari daftar.
                                    // Meski tampil di row, penghapusan tetap dijalankan oleh store sebagai pemilik data.
                                    Button(role: .destructive) {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            store.remove(id: id)
                                        }
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.subheadline)
                                            .frame(width: 36, height: 36)
                                    }
                                    .background(.red.opacity(0.1), in: Circle())
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
        .navigationTitle("TodoTri")
        .navigationBarTitleDisplayMode(.large)
        // *ADDED* onAppear = pintu masuk restore preferensi kecil.
        // Ia dipanggil ketika view muncul, sehingga filter terasa "ingat pilihan terakhir".
        .onAppear(perform: loadFilterFromDefaults)
        .onChange(of: selectedFilter) { newValue in
            // Setiap perubahan filter langsung dipersist.
            // Mekanisme ini membuat workflow simpan sederhana dan konsisten tanpa tombol Save.
            saveFilterToDefaults(newValue)
        }
        .onChange(of: selectedSort) { newValue in
            saveSortToDefaults(newValue)
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Menu {
                    Text(auth.user?.email ?? "Signed in")

                    Button(role: .destructive) {
                        auth.signOut()
                    } label: {
                        Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } label: {
                    Image(systemName: "person.circle")
                }
            }

            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            store.markAllAsDone()
                        }
                    } label: {
                        Label("Mark all as done", systemImage: "checkmark.circle")
                    }

                    Button(role: .destructive) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            store.clearCompleted()
                        }
                    } label: {
                        Label("Clear completed", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $isShowingCreateSheet) {
            NewTaskSheet { title, notes, priority, dueDate in
                withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
                    store.add(title: title, notes: notes, priority: priority, dueDate: dueDate)
                }
            }
        }
    }
}

struct StatsHeaderView: View {
    // @ObservedObject dipakai karena view ini hanya membaca dan menampilkan data store.
    // View ini tidak membuat store baru dan tidak memiliki store tersebut.
    // Jika data store berubah, tampilan statistik ikut refresh.
    // Ini cocok untuk view yang fungsinya presentasi murni, bukan pemilik data.
    @ObservedObject var store: TodoStore

    var body: some View {
        // Statistik dihitung langsung dari source of truth yang sama dengan list.
        // Karena sumbernya sama, angka Active, Done, dan Total tidak bisa saling bertentangan.
        let doneCount = store.items.filter { $0.isDone }.count
        let total = store.items.count
        let openCount = max(total - doneCount, 0)
        let completionRate = total == 0 ? 0 : Double(doneCount) / Double(total)

        VStack(spacing: 10) {
            HStack(spacing: 10) {
                StatCard(title: "Active", value: "\(openCount)", icon: "bolt.fill", tint: .orange)
                StatCard(title: "Done", value: "\(doneCount)", icon: "checkmark.seal.fill", tint: .green)
                StatCard(title: "Total", value: "\(total)", icon: "square.stack.3d.up.fill", tint: .blue)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Completion")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int(completionRate * 100))%")
                        .font(.caption.weight(.semibold))
                }
                ProgressView(value: completionRate)
                    .tint(.green)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.thinMaterial))
        }
        .frame(maxWidth: .infinity)
    }
}

struct AuthLoadingView: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(.systemTeal).opacity(0.18), Color(.systemBlue).opacity(0.14), Color(.systemBackground)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 14) {
                ProgressView()
                    .scaleEffect(1.2)
                Text("Checking session...")
                    .font(.headline)
                Text("Preparing your workspace")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(28)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.ultraThinMaterial))
            .padding()
        }
    }
}

struct AuthView: View {
    @EnvironmentObject var auth: FirebaseAuthManager
    @State private var email: String = ""
    @State private var password: String = ""
    @State private var mode: AuthMode = .signIn
    @FocusState private var emailFocused: Bool

    enum AuthMode: String, CaseIterable, Identifiable {
        case signIn = "Sign In"
        case signUp = "Create Account"

        var id: String { rawValue }
    }

    private var canSubmit: Bool {
        !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !auth.isBusy
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(.systemIndigo).opacity(0.25), Color(.systemTeal).opacity(0.18), Color(.systemBackground)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 42, weight: .bold))
                            .foregroundStyle(.blue)

                        Text("Todotri")
                            .font(.largeTitle.bold())
                        Text("Sign in with email to sync your tasks with Firebase.")
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 24)

                    VStack(spacing: 14) {
                        Picker("Mode", selection: $mode) {
                            ForEach(AuthMode.allCases) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)

                        VStack(spacing: 12) {
                            TextField("Email", text: $email)
                                .textInputAutocapitalization(.never)
                                .keyboardType(.emailAddress)
                                .disableAutocorrection(true)
                                .focused($emailFocused)
                                .padding(14)
                                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.thinMaterial))

                            SecureField("Password", text: $password)
                                .padding(14)
                                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.thinMaterial))
                        }

                        if let errorMessage = auth.errorMessage {
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        Button {
                            Task {
                                switch mode {
                                case .signIn:
                                    await auth.signIn(email: email, password: password)
                                case .signUp:
                                    await auth.signUp(email: email, password: password)
                                }
                            }
                        } label: {
                            HStack {
                                Spacer()
                                if auth.isBusy {
                                    ProgressView()
                                        .tint(.white)
                                } else {
                                    Text(mode.rawValue)
                                        .fontWeight(.semibold)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 14)
                            .foregroundStyle(.white)
                            .background(canSubmit ? Color.blue : Color.gray.opacity(0.35), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(!canSubmit)

                        Text("Firebase Authentication akan memakai email/password. Google sign-in bisa ditambahkan setelah URL scheme dan GoogleSignIn SDK disiapkan.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(18)
                    .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.ultraThinMaterial))
                    .shadow(color: .black.opacity(0.08), radius: 18, x: 0, y: 10)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
        }
        .onAppear {
            emailFocused = true
        }
    }
}

struct StatCard: View {
    // StatCard menerima data siap tampil dari parent.
    // Dia tidak peduli data itu didapat dari mana, karena tugasnya hanya memvisualisasikan angka.
    let title: String
    let value: String
    let icon: String
    let tint: Color

    var body: some View {
        // Komponen kecil seperti ini memudahkan reuse dan membuat layout utama lebih mudah dibaca.
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(value)
                .font(.title3.bold())
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.thinMaterial)
        )
    }
}

struct TodoRowView: View {
    // @Binding dipakai karena baris task tidak memiliki data todo sendiri.
    // Baris ini hanya menerima akses ke satu item dari parent, lalu dapat mengubahnya.
    // Contohnya saat tombol check ditekan, isDone berubah dan perubahan itu langsung kembali ke sumber data.
    // Ini bukan copy data; ini koneksi dua arah ke item asli.
    @Binding var todo: TodoItem

    var body: some View {
        // Row ini adalah representasi singkat dari satu task.
        // Semua informasi yang tampil berasal dari todo yang sedang di-bind.
        HStack(spacing: 12) {
            Button {
                // Toggle di sini mengubah data pada sumbernya.
                // Karena binding menunjuk ke item asli, list, detail, dan statistik akan tetap sinkron.
                withAnimation(.easeInOut(duration: 0.2)) {
                    todo.isDone.toggle()
                }
            } label: {
                Image(systemName: todo.isDone ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(todo.isDone ? .green : .secondary)
                    .font(.title3)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                // Strikethrough dipakai sebagai sinyal visual bahwa tugas sudah selesai.
                Text(todo.title)
                    .fontWeight(.semibold)
                    .strikethrough(todo.isDone, color: .secondary)

                if !todo.notes.isEmpty {
                    // Notes hanya ditampilkan kalau memang ada isi.
                    // Ini membuat row tetap ringkas dan fokus pada informasi penting.
                    Text(todo.notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    Label(todo.priority.title, systemImage: todo.priority.icon)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(todo.priority.tint.opacity(0.15), in: Capsule())

                    if let dueDate = todo.dueDate {
                        Label(dueDate.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                            .font(.caption2)
                            .foregroundStyle(todo.isOverdue ? .red : .secondary)
                    }
                }
            }

            Spacer(minLength: 8)

            // Chevron memberi petunjuk bahwa row ini bisa dibuka untuk melihat/edit detail.
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.06), radius: 8, x: 0, y: 4)
        )
    }
}

struct TodoDetailView: View {
    // Detail view juga memakai @Binding karena ia mengedit task yang sama dengan list.
    // Jadi perubahan title, notes, atau status selesai akan langsung tersimpan ke data asli.
    // Ini contoh paling jelas bahwa child view bisa menjadi editor dari data milik parent.
    @Binding var todo: TodoItem

    // Callback delete ini dipakai karena aksi hapus dilakukan oleh parent yang memegang store.
    // Child view hanya meminta agar parent melakukan penghapusan.
    // Pola callback seperti ini menjaga tanggung jawab tetap jelas.
    let onDelete: () -> Void

    var body: some View {
        // Form digunakan karena detail editor ini berisi kontrol input yang sifatnya terstruktur.
        // Section memecah isi layar menjadi bagian yang mudah dibaca dan dipelajari.
        Form {
            Section {
                // Toggle ini langsung mengubah isDone di item asli.
                // User mengubah status, lalu binding meneruskan perubahan itu ke sumber data.
                Toggle("Mark as completed", isOn: $todo.isDone)
            } header: {
                Text("Progress")
            }

            Section {
                // Dua TextField ini mengedit properti yang sama dengan list.
                // Karena memakai binding, perubahan di sini langsung tampak di row dan statistik.
                TextField("Task title", text: $todo.title)
                TextField("Detailed notes", text: $todo.notes, axis: .vertical)
                    .lineLimit(4...8)
            } header: {
                Text("Details")
            }

            Section {
                Picker("Priority", selection: $todo.priority) {
                    ForEach(TodoPriority.allCases) { priority in
                        Label(priority.title, systemImage: priority.icon)
                            .tag(priority)
                    }
                }

                Toggle(
                    "Set due date",
                    isOn: Binding(
                        get: { todo.dueDate != nil },
                        set: { isEnabled in
                            if isEnabled {
                                todo.dueDate = todo.dueDate ?? Calendar.current.date(byAdding: .day, value: 1, to: .now)
                            } else {
                                todo.dueDate = nil
                            }
                        }
                    )
                )

                if todo.dueDate != nil {
                    DatePicker(
                        "Due date",
                        selection: Binding(
                            get: { todo.dueDate ?? .now },
                            set: { todo.dueDate = $0 }
                        ),
                        displayedComponents: [.date, .hourAndMinute]
                    )
                }
            } header: {
                Text("Planning")
            }

            Section {
                // Tombol hapus dibuat destruktif agar niat aksinya jelas bagi user.
                // Setelah ditekan, aksi diteruskan ke callback onDelete yang dimiliki parent.
                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Text("Delete Task")
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Task Details")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct NewTaskSheet: View {
    @Environment(\.dismiss) private var dismiss

    let onSave: (_ title: String, _ notes: String, _ priority: TodoPriority, _ dueDate: Date?) -> Void

    @State private var title: String = ""
    @State private var notes: String = ""
    @State private var priority: TodoPriority = .medium
    @State private var includeDueDate: Bool = false
    @State private var dueDate: Date = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
    @FocusState private var titleFocused: Bool

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Task") {
                    TextField("Task title", text: $title)
                        .textInputAutocapitalization(.sentences)
                        .focused($titleFocused)

                    TextField("Notes (optional)", text: $notes, axis: .vertical)
                        .lineLimit(3...6)
                }

                Section("Priority") {
                    Picker("Priority", selection: $priority) {
                        ForEach(TodoPriority.allCases) { item in
                            Label(item.title, systemImage: item.icon)
                                .tag(item)
                        }
                    }
                }

                Section("Schedule") {
                    Toggle("Set due date", isOn: $includeDueDate)

                    if includeDueDate {
                        DatePicker("Due date", selection: $dueDate, displayedComponents: [.date, .hourAndMinute])
                    }
                }
            }
            .navigationTitle("New Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Save") {
                        onSave(
                            title.trimmingCharacters(in: .whitespacesAndNewlines),
                            notes.trimmingCharacters(in: .whitespacesAndNewlines),
                            priority,
                            includeDueDate ? dueDate : nil
                        )
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
        }
        .onAppear {
            titleFocused = true
        }
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
    }
}

final class FirebaseTodoSyncService {
    static let shared = FirebaseTodoSyncService()

    private let usersCollectionName = "users"
    private let listsCollectionName = "lists"
    private let defaultListDocumentID = "default-list"
    private let legacyCollectionName = "todotri"

    private init() {}

    func upload(items: [TodoItem]) async {
        #if canImport(FirebaseFirestore)
        guard let uid = Auth.auth().currentUser?.uid else { return }

        let payload: [String: Any] = [
            "items": items.map { $0.firebaseMap },
            "updatedAt": Date().timeIntervalSince1970
        ]

        do {
            try await Firestore.firestore()
                .collection(usersCollectionName)
                .document(uid)
                .collection(listsCollectionName)
                .document(defaultListDocumentID)
                .setData(payload, merge: true)
        } catch {
            print("Failed to upload items to Firebase: \(error)")
        }
        #endif
    }

    func fetchItems() async -> [TodoItem]? {
        #if canImport(FirebaseFirestore)
        guard let uid = Auth.auth().currentUser?.uid else { return nil }

        do {
            let document = try await Firestore.firestore()
                .collection(usersCollectionName)
                .document(uid)
                .collection(listsCollectionName)
                .document(defaultListDocumentID)
                .getDocument()

            if let rawItems = document.data()?["items"] as? [[String: Any]] {
                return rawItems.compactMap(TodoItem.init(firebaseMap:))
            }

            if let migrated = try await migrateLegacyListIfNeeded(uid: uid) {
                return migrated
            }

            return nil
        } catch {
            print("Failed to fetch items from Firebase: \(error)")
            return nil
        }
        #else
        return nil
        #endif
    }

    #if canImport(FirebaseFirestore)
    private func migrateLegacyListIfNeeded(uid: String) async throws -> [TodoItem]? {
        let legacyDocument = try await Firestore.firestore()
            .collection(legacyCollectionName)
            .document(defaultListDocumentID)
            .getDocument()

        guard let rawItems = legacyDocument.data()?["items"] as? [[String: Any]] else {
            return nil
        }

        let decoded = rawItems.compactMap(TodoItem.init(firebaseMap:))
        guard !decoded.isEmpty else { return nil }

        let payload: [String: Any] = [
            "items": decoded.map { $0.firebaseMap },
            "updatedAt": Date().timeIntervalSince1970,
            "migratedFromLegacy": true
        ]

        try await Firestore.firestore()
            .collection(usersCollectionName)
            .document(uid)
            .collection(listsCollectionName)
            .document(defaultListDocumentID)
            .setData(payload, merge: true)

        return decoded
    }
    #endif
}

private extension TodoItem {
    var isOverdue: Bool {
        guard !isDone, let dueDate else { return false }
        return dueDate < .now
    }

    var firebaseMap: [String: Any] {
        var payload: [String: Any] = [
            "id": id.uuidString,
            "title": title,
            "notes": notes,
            "isDone": isDone,
            "priority": priority.rawValue,
            "createdAt": createdAt.timeIntervalSince1970
        ]

        if let dueDate {
            payload["dueDate"] = dueDate.timeIntervalSince1970
        }

        return payload
    }

    init?(firebaseMap: [String: Any]) {
        guard
            let idString = firebaseMap["id"] as? String,
            let id = UUID(uuidString: idString),
            let title = firebaseMap["title"] as? String,
            let notes = firebaseMap["notes"] as? String,
            let isDone = firebaseMap["isDone"] as? Bool
        else {
            return nil
        }

        let priorityRaw = firebaseMap["priority"] as? Int ?? TodoPriority.medium.rawValue
        let priority = TodoPriority(rawValue: priorityRaw) ?? .medium

        let createdAt = (firebaseMap["createdAt"] as? TimeInterval).map(Date.init(timeIntervalSince1970:)) ?? .now
        let dueDate = (firebaseMap["dueDate"] as? TimeInterval).map(Date.init(timeIntervalSince1970:))

        self.init(
            id: id,
            title: title,
            notes: notes,
            isDone: isDone,
            priority: priority,
            createdAt: createdAt,
            dueDate: dueDate
        )
    }
}

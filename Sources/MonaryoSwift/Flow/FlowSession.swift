import Foundation

/// Bir akış gösteriminin arayüzden bağımsız (saf) durum makinesi: geçmiş, seçimler, ilerleme kuralları ve olaylar.
struct FlowSession: Sendable {
    /// Oturumun dışında yürütülecek iş. `paywall` ve `notifications` bitince `resume()` çağrılır.
    enum Effect: Sendable, Equatable {
        case none
        case paywall(placement: String)
        case notifications
        case openURL(URL)
    }

    let flow: MonaryoFlow
    /// Gösterim başına üretilen UUID v4.
    let sessionID: String
    private(set) var currentIndex = 0
    /// Ekran her değiştiğinde artar; aynı ekrana dönüş de yeni ziyarettir.
    private(set) var visit = 0
    /// Soru kimliği → seçili seçenekler (belge sırasıyla).
    private(set) var selections: [String: [String]] = [:]
    /// Sonucu beklenen paywall ya da izin eylemi.
    private(set) var pendingAction: FlowAction?
    private(set) var result: FlowResult?
    private(set) var isStarted = false

    private var history: [Int] = []
    private var sentAnswers: [String: [String]] = [:]
    private var sequence = 0
    private var events: [FlowEventDraft] = []

    init(flow: MonaryoFlow, sessionID: String = UUID().uuidString.lowercased()) {
        self.flow = flow
        self.sessionID = sessionID
    }

    var screen: FlowScreen { flow.document.screens[currentIndex] }
    var canGoBack: Bool { !history.isEmpty }

    private var isIdle: Bool { isStarted && result == nil && pendingAction == nil }

    private var hasRequiredAnswers: Bool {
        screen.questions.allSatisfy { !$0.isRequired || !(selections[$0.id] ?? []).isEmpty }
    }

    func isSelected(_ optionID: String, in questionID: String) -> Bool {
        selections[questionID]?.contains(optionID) ?? false
    }

    /// Eylemi taşıyan düğme etkin mi?
    func canPerform(_ action: FlowAction) -> Bool {
        guard isIdle else { return false }
        if action == .back { return canGoBack }
        return !action.requiresAnswers || hasRequiredAnswers
    }

    /// Biriken olayları sırayla verir ve listeyi boşaltır.
    mutating func drainEvents() -> [FlowEventDraft] {
        defer { events = [] }
        return events
    }

    // MARK: - Geçişler

    /// Akış ilk kez göründüğünde çağrılır; sonraki çağrılar etkisizdir.
    mutating func start() {
        guard !isStarted, result == nil else { return }
        isStarted = true
        emit(.viewed)
        emit(.screenViewed, screenID: screen.id)
    }

    mutating func perform(_ action: FlowAction) -> Effect {
        guard canPerform(action) else { return .none }
        switch action {
        case .next: advance(sendingAnswers: true)
        case .goTo(let target): go(to: target, sendingAnswers: true)
        case .back: goBack()
        case .complete: complete(sendingAnswers: true)
        case .close: close()
        case .openURL(let url): return .openURL(url)
        case .showPaywall(let placement, _):
            pendingAction = action
            return .paywall(placement: placement)
        case .requestNotifications:
            pendingAction = action
            return .notifications
        }
        return .none
    }

    /// Seçeneğe dokunuş: tek seçimde seçer, çok seçimde değiştirir; seçeneğin eylemi varsa hemen çalıştırır.
    mutating func select(_ optionID: String, in questionID: String) -> Effect {
        guard isIdle, let question = screen.questions.first(where: { $0.id == questionID }),
              let option = question.options.first(where: { $0.id == optionID })
        else { return .none }
        if question.allowsMultiple {
            var chosen = Set(selections[questionID] ?? [])
            if chosen.remove(optionID) == nil { chosen.insert(optionID) }
            selections[questionID] = question.options.map(\.id).filter(chosen.contains)
        } else {
            selections[questionID] = [optionID]
        }
        return option.action.map { perform($0) } ?? .none
    }

    /// Ekranın atlama düğmesi: zorunlu soruyu beklemez, yanıt göndermez.
    mutating func skip() {
        guard isIdle, let action = screen.skip?.action else { return }
        switch action {
        case .next: advance(sendingAnswers: false)
        case .goTo(let target): go(to: target, sendingAnswers: false)
        case .complete: complete(sendingAnswers: false)
        case .close: close()
        default: break
        }
    }

    /// Paywall ya da izin penceresi kapandı; sonuç ne olursa olsun `then` uygulanır.
    mutating func resume() {
        guard let action = pendingAction else { return }
        pendingAction = nil
        guard result == nil else { return }
        switch action {
        case .showPaywall(_, let then), .requestNotifications(let then):
            switch then {
            case .next: advance(sendingAnswers: true)
            case .complete: complete(sendingAnswers: true)
            case .stay: break
            }
        default: break
        }
    }

    /// Sistem geri hareketi (VoiceOver kaçış hareketi, Escape): izin varsa geri, yoksa kapatma, o da yoksa etkisiz.
    mutating func systemBack() {
        guard isIdle else { return }
        if canGoBack, flow.document.backButton {
            goBack()
        } else if flow.document.closeButton {
            close()
        }
    }

    /// Akışı tamamlamadan bitirir. Süren paywall ya da izin eylemi varken de çalışır: uygulama akışı her an kapatabilir.
    mutating func close() {
        guard isStarted else { return }
        finish(.dismissed)
    }

    // MARK: - Yardımcılar

    private mutating func advance(sendingAnswers: Bool) {
        let next = currentIndex + 1
        guard next < flow.document.screens.count else {
            complete(sendingAnswers: sendingAnswers)
            return
        }
        move(to: next, sendingAnswers: sendingAnswers)
    }

    private mutating func go(to screenID: String, sendingAnswers: Bool) {
        guard let index = flow.document.screens.firstIndex(where: { $0.id == screenID }) else { return }
        move(to: index, sendingAnswers: sendingAnswers)
    }

    private mutating func move(to index: Int, sendingAnswers: Bool) {
        if sendingAnswers { sendAnswers() }
        history.append(currentIndex)
        show(index)
    }

    private mutating func goBack() {
        guard let previous = history.popLast() else { return }
        show(previous)
    }

    private mutating func show(_ index: Int) {
        currentIndex = index
        visit += 1
        emit(.screenViewed, screenID: screen.id)
    }

    private mutating func complete(sendingAnswers: Bool) {
        if sendingAnswers { sendAnswers() }
        finish(.completed)
    }

    private mutating func finish(_ status: FlowResult.Status) {
        guard result == nil else { return }
        emit(status == .completed ? .completed : .dismissed, screenID: screen.id)
        result = FlowResult(status: status, answers: sentAnswers.filter { !$0.value.isEmpty }, lastScreenID: screen.id)
    }

    /// Ekrandaki yanıtları bildirir. Değişmeyen yanıt yeniden gönderilmez; gönderildikten sonra temizlenen yanıt boş listeyle
    /// bildirilir.
    private mutating func sendAnswers() {
        for question in screen.questions {
            let selected = selections[question.id] ?? []
            guard selected != sentAnswers[question.id] ?? [] else { continue }
            sentAnswers[question.id] = selected
            emit(.answer, screenID: screen.id, questionID: question.id, optionIDs: selected)
        }
    }

    private mutating func emit(
        _ type: FlowEventType,
        screenID: String? = nil,
        questionID: String? = nil,
        optionIDs: [String]? = nil
    ) {
        events.append(FlowEventDraft(
            type: type,
            flowId: flow.id,
            flowVersion: flow.version,
            sessionId: sessionID,
            sequence: sequence,
            screenId: screenID,
            questionId: questionID,
            optionIds: optionIDs
        ))
        sequence += 1
    }
}

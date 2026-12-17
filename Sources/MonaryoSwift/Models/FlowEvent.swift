import Foundation

/// Akış olay türleri (sözleşme 3.13.2).
enum FlowEventType: String, Sendable {
    case viewed = "flow_viewed"
    case screenViewed = "flow_screen_viewed"
    case answer = "flow_answer"
    case completed = "flow_completed"
    case dismissed = "flow_dismissed"
}

/// Akış oturumunun ürettiği, henüz kimlik/zaman/kullanıcı eklenmemiş olay.
struct FlowEventDraft: Sendable, Equatable {
    let type: FlowEventType
    let flowId: String
    let flowVersion: Int
    let sessionId: String
    let sequence: Int
    var screenId: String?
    var questionId: String?
    var optionIds: [String]?
}

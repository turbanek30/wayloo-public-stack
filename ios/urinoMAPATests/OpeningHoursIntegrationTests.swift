import Foundation
import Testing
@testable import LooCation

@Suite @MainActor
struct OpeningHoursIntegrationTests {
    func dto() throws -> ToiletDTO {
        let data = Data(#"{"id":"fixture","name":"NYC library","type":"public","rating":0,"lat":40.7,"lng":-74,"created_at":"2026-10-09T12:00:00Z","created_by":"system","timezone":"America/New_York","opening_hours":"Mo-Su off","opening_week":[{"weekday":1,"is_closed":1,"open_from":null,"open_to":null,"timezone":"America/New_York","scope":"venue","qualifier":null},{"weekday":7,"is_closed":1,"open_from":null,"open_to":null,"timezone":"America/New_York","scope":"venue","qualifier":null}]}"#.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ToiletDTO.self, from: data)
    }
    @Test func apiMetadataSurvivesDomainAndDiskRoundTrip() throws {
        let model = try dto().toDomain()
        #expect(model.timezone == "America/New_York")
        #expect(model.openingWeek?.count == 2)
        let stored = try JSONEncoder().encode(model)
        let restored = try JSONDecoder().decode(Toilet.self, from: stored)
        #expect(restored.timezone == model.timezone)
        #expect(restored.openingWeek == model.openingWeek)
        let instant = ISO8601DateFormatter().date(from:"2026-10-12T16:00:00Z")!
        #expect(restored.openingSchedule.isOpen(at: instant) == false)
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ToiletDTO(model: restored))) as! [String:Any]
        #expect(encoded["timezone"] as? String == "America/New_York")
        #expect((encoded["opening_week"] as? [Any])?.count == 2)
    }
    @Test func olderApiPayloadDecodesAndNeverAssumesPhoneZone() throws {
        let data = Data(#"{"id":"legacy","name":"Legacy","type":"public","rating":0,"lat":40.7,"lng":-74,"created_at":"2026-10-09T12:00:00Z","created_by":"system","open_from":"09:00","open_to":"17:00"}"#.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let model = try decoder.decode(ToiletDTO.self, from: data).toDomain()
        #expect(model.timezone == nil)
        #expect(model.openingWeek == nil)
        #expect(model.isOpenNow == nil)
    }
}

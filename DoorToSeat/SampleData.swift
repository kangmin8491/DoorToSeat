import Foundation

/// Demo data so judges can try the app without weeks of real commutes.
/// Shown only in sample mode and stored separately from real records.
enum SampleData {
    static func make(now: Date = .now) -> AppData {
        let cal = Calendar.current
        let dorm = Origin(name: "Dorm")
        let family = Origin(name: "Family home")
        let science = Room(name: "204", building: "Science Hall")
        let humanities = Room(name: "101", building: "Humanities Hall")

        let biologyMon = Course(title: "Intro to Biology", roomID: science.id, weekday: 2, startMinute: 9 * 60)
        let englishTue = Course(title: "Academic English", roomID: humanities.id, weekday: 3, startMinute: 10 * 60 + 30)
        let biologyWed = Course(title: "Intro to Biology", roomID: science.id, weekday: 4, startMinute: 9 * 60)
        let englishThu = Course(title: "Academic English", roomID: humanities.id, weekday: 5, startMinute: 10 * 60 + 30)
        let chemFri = Course(title: "Chemistry Lab", roomID: science.id, weekday: 6, startMinute: 13 * 60)
        let courses = [biologyMon, englishTue, biologyWed, englishThu, chemFri]

        // Door-to-building minutes by route, used in order. 52 = the day the bus was missed.
        var routes: [String: [Int]] = [
            "dorm-science": [38, 41, 37, 52, 39, 36, 40, 38],
            "dorm-humanities": [24, 22, 26, 23, 25, 24],
            "family-science": [58, 63, 61],
        ]
        let typical = ["dorm-science": 39, "dorm-humanities": 24, "family-science": 60]
        let prepMinutes = [36, 40, 33, 37, 38, 35, 39, 34, 37, 36]
        let doorMinutes = [5, 4, 6, 5, 3, 5, 4, 6, 5, 5]

        var sessions: [CommuteSession] = []
        var n = 0
        for daysAgo in (1...18).reversed() {
            guard let day = cal.date(byAdding: .day, value: -daysAgo, to: cal.startOfDay(for: now)) else { continue }
            let weekday = cal.component(.weekday, from: day)
            guard let course = courses.filter({ $0.weekday == weekday }).min(by: { $0.startMinute < $1.startMinute })
            else { continue }
            // Mondays start from the family home after the weekend.
            let origin = weekday == 2 ? family : dorm
            let routeKey = (weekday == 2 ? "family-" : "dorm-") + (course.roomID == science.id ? "science" : "humanities")
            guard var queue = routes[routeKey], !queue.isEmpty, let usual = typical[routeKey] else { continue }
            let travel = queue.removeFirst()
            routes[routeKey] = queue

            let classStart = Fmt.date(forMinute: course.startMinute, on: day)
            let leftHome = classStart.addingTimeInterval(Double(-5 - usual + n % 3 - 1) * 60)
            let arrived = leftHome.addingTimeInterval(Double(travel) * 60)
            let ready = leftHome.addingTimeInterval(-Double(doorMinutes[n % doorMinutes.count]) * 60)
            let prepStart = ready.addingTimeInterval(-Double(prepMinutes[n % prepMinutes.count]) * 60)
            var note = ""
            if travel >= 50 && origin.id == dorm.id { note = "Missed the bus" }
            if origin.id == family.id { note = "Came from family home" }

            sessions.append(CommuteSession(
                courseID: course.id, originID: origin.id, roomID: course.roomID, classStart: classStart,
                prepStart: prepStart, ready: ready, leftHome: leftHome,
                entrance: arrived,
                seated: arrived.addingTimeInterval(Double(2 + n % 3) * 60), note: note))
            n += 1
        }

        var data = AppData()
        data.rooms = [science, humanities]
        data.origins = [dorm, family]
        data.currentOriginID = dorm.id
        data.courses = courses
        data.sessions = sessions
        return data
    }
}

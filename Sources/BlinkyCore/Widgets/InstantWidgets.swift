import Foundation

/// Everyday questions so plain that they need no model: "what time is it", "რა ამინდია". They are answered
/// the moment they are asked. Anything with more to it ("…in Paris", "will I need a coat") goes to the model.
enum InstantWidgets {
    /// `text` is normalized: lowercase, single spaces, no closing punctuation.
    static func request(for text: String) -> WidgetRequest? {
        let words = text.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: ",", with: "")
        return questions[words] ?? timer(words)
    }

    private static let questions: [String: WidgetRequest] = {
        let groups: [(WidgetRequest, [String])] = [
            (.clock(zone: nil), ["what time is it", "what's the time", "what is the time", "what time is it now", "time", "show me the time",
                                 "რომელი საათია", "რომელი საათია ახლა", "ახლა რომელი საათია", "რა დროა", "საათი რამდენია"]),
            (.date, ["what day is it", "what day is it today", "what's the date", "what is the date", "what's today's date", "what's the date today",
                     "რა დღეა", "რა დღეა დღეს", "დღეს რა დღეა", "რა რიცხვია", "რა რიცხვია დღეს", "დღეს რა რიცხვია"]),
            (.weather(place: nil, .now), ["weather", "the weather", "what's the weather", "what is the weather", "how's the weather", "how is the weather",
                                          "what's the weather like", "what is the weather like", "what's the weather today", "what's the weather like today",
                                          "what is the weather today", "how's the weather today", "show me the weather",
                                          "ამინდი", "რა ამინდია", "როგორი ამინდია", "რა ამინდია დღეს", "დღეს რა ამინდია", "როგორი ამინდია დღეს",
                                          "დღეს როგორი ამინდია", "რა ამინდია გარეთ", "რა ამინდია ახლა", "როგორი ამინდია გარეთ", "მაჩვენე ამინდი"]),
            (.weather(place: nil, .tomorrow), ["what's the weather tomorrow", "what's the weather like tomorrow", "how's the weather tomorrow",
                                               "what will the weather be tomorrow", "what will the weather be like tomorrow", "weather tomorrow",
                                               "რა ამინდი იქნება ხვალ", "ხვალ რა ამინდი იქნება", "როგორი ამინდი იქნება ხვალ", "ხვალ როგორი ამინდი იქნება",
                                               "რა ამინდია ხვალ", "ხვალ რა ამინდია"]),
            (.weather(place: nil, .week), ["what's the weather this week", "how's the weather this week", "what's the forecast", "weather this week",
                                           "რა ამინდი იქნება ამ კვირაში", "ამ კვირაში რა ამინდი იქნება", "როგორი ამინდი იქნება ამ კვირაში"]),
            (.calendar(.today), ["what's on my calendar", "what's on my calendar today", "what do i have today", "show my calendar", "show me my calendar",
                                 "what's my schedule today", "what meetings do i have today", "do i have any meetings today",
                                 "რა მაქვს დღეს", "დღეს რა მაქვს", "რა მაქვს დღეს კალენდარში", "დღეს რა მაქვს კალენდარში", "რა მაქვს კალენდარში",
                                 "რა შეხვედრები მაქვს დღეს", "დღეს რა შეხვედრები მაქვს", "მაჩვენე კალენდარი"]),
            (.calendar(.tomorrow), ["what's on my calendar tomorrow", "what do i have tomorrow", "what meetings do i have tomorrow",
                                    "რა მაქვს ხვალ", "ხვალ რა მაქვს", "რა შეხვედრები მაქვს ხვალ", "ხვალ რა შეხვედრები მაქვს", "ხვალ რა მაქვს კალენდარში"]),
            (.calendar(.week), ["what's on my calendar this week", "what do i have this week", "რა მაქვს ამ კვირაში", "ამ კვირაში რა მაქვს"]),
            (.reminders(.today), ["what are my reminders today", "what are my reminders for today", "რა შეხსენებები მაქვს დღეს", "დღეს რა შეხსენებები მაქვს"]),
            (.reminders(.all), ["what are my reminders", "show my reminders", "show me my reminders", "my reminders",
                                "მაჩვენე შეხსენებები", "მაჩვენე ჩემი შეხსენებები", "რა შეხსენებები მაქვს"]),
            (.timers, ["how much time is left", "how long is left", "how long is left on my timer", "how much time is left on my timer",
                       "რამდენი დარჩა", "რამდენი დრო დარჩა", "ტაიმერზე რამდენი დარჩა"]),
            (.cancelTimer(name: nil), ["cancel the timer", "stop the timer", "cancel timer", "stop timer", "cancel my timer",
                                       "გააუქმე ტაიმერი", "გამორთე ტაიმერი", "გააჩერე ტაიმერი"]),
            (.battery, ["battery", "how much battery do i have", "how much battery is left", "what's my battery",
                        "რამდენი პროცენტი ბატარეა მაქვს", "ბატარეა რამდენია", "რამდენია ბატარეა"]),
        ]
        var found: [String: WidgetRequest] = [:]
        for (request, phrases) in groups { for phrase in phrases { found[phrase] = request } }
        return found
    }()

    /// "set a timer for 10 minutes", "10 minute timer", "დააყენე ტაიმერი 10 წუთზე". Only with one number in digits.
    private static func timer(_ text: String) -> WidgetRequest? {
        guard text.contains("timer") || text.contains("ტაიმერ") else { return nil }
        let unit = #"(second|seconds|sec|minute|minutes|min|hour|hours|წამ\p{L}*|წუთ\p{L}*|საათ\p{L}*)"#
        let patterns = [
            #"^(?:set |start |put on )?(?:a |the |me a )?timer (?:for |to )?(\d{1,3}) ?"# + unit + "$",
            #"^(?:set |start |put on )?(?:a |an |the )?(\d{1,3})[ -]?"# + unit + " timer$",
            #"^(?:დააყენე|ჩართე|დამიყენე|ჩამირთე|დაიწყე)? ?ტაიმერი (\d{1,3}) ?"# + unit + "$",
            #"^(?:დააყენე|ჩართე|დამიყენე|ჩამირთე|დაიწყე)? ?(\d{1,3}) ?"# + unit + " ტაიმერი$",
            #"^(\d{1,3}) ?"# + unit + " (?:დააყენე|ჩართე|დამიყენე|ჩამირთე) ტაიმერი$",
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let number = Range(match.range(at: 1), in: text).flatMap({ Int(text[$0]) }),
                  let unit = Range(match.range(at: 2), in: text).map({ text[$0] }) else { continue }
            let scale = unit.hasPrefix("s") || unit.hasPrefix("წამ") ? 1 : unit.hasPrefix("h") || unit.hasPrefix("საათ") ? 3600 : 60
            guard number > 0, number * scale <= 86_400 else { return nil }
            return .startTimer(seconds: number * scale, name: nil)
        }
        return nil
    }
}

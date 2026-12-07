import Testing
@testable import AguCore

@Test(arguments: [
    (5, "早上好"), (11, "早上好"), (12, "下午好"), (17, "下午好"),
    (18, "晚上好"), (23, "晚上好"), (0, "晚上好"), (4, "晚上好"),
])
func greetingByHour(hour: Int, expected: String) {
    #expect(Greeting.text(hour: hour) == expected)
}

@Test func greetingWithNickname() {
    #expect(Greeting.text(hour: 8, nickname: "小王") == "早上好，小王")
    #expect(Greeting.text(hour: 8, nickname: "  ") == "早上好")
    #expect(Greeting.text(hour: 20, nickname: "") == "晚上好")
}


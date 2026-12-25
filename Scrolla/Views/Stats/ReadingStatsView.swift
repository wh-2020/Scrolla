import SwiftData
import SwiftUI

struct ReadingStatsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ReadingSession.startedAt, order: .reverse) private var sessions: [ReadingSession]
    @Query private var books: [Book]

    private var todayMinutes: Int {
        let cal = Calendar.current
        let secs = sessions
            .filter { cal.isDateInToday($0.startedAt) }
            .reduce(0) { $0 + $1.durationSeconds }
        return max(0, secs / 60)
    }

    private var weekMinutes: Int {
        let cal = Calendar.current
        guard let sevenDaysAgo = cal.date(byAdding: .day, value: -6, to: cal.startOfDay(for: .now)) else { return 0 }
        let secs = sessions
            .filter { $0.startedAt >= sevenDaysAgo }
            .reduce(0) { $0 + $1.durationSeconds }
        return max(0, secs / 60)
    }

    private var streakDays: Int {
        let cal = Calendar.current
        let uniqueDays = Set(sessions.map { cal.startOfDay(for: $0.startedAt) })
        var streak = 0
        var cursor = cal.startOfDay(for: .now)
        while uniqueDays.contains(cursor) {
            streak += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }
        return streak
    }

    private var completedBooksCount: Int {
        books.filter { $0.readingProgress >= 0.99 }.count
    }

    private var last7DaysData: [(label: String, minutes: Int)] {
        let cal = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "E"

        return (0..<7).reversed().map { offset in
            let day = cal.date(byAdding: .day, value: -offset, to: cal.startOfDay(for: .now)) ?? .now
            let secs = sessions
                .filter { cal.isDate($0.startedAt, inSameDayAs: day) }
                .reduce(0) { $0 + $1.durationSeconds }
            let label = offset == 0 ? "今天" : formatter.string(from: day)
            return (label, max(0, secs / 60))
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        statCard(title: "今日阅读", value: "\(todayMinutes)", unit: "分钟", icon: "clock.fill", tint: .blue)
                        statCard(title: "本周累计", value: "\(weekMinutes)", unit: "分钟", icon: "calendar", tint: .indigo)
                        statCard(title: "连续阅读", value: "\(streakDays)", unit: "天", icon: "flame.fill", tint: .orange)
                        statCard(title: "已读完", value: "\(completedBooksCount)", unit: "本", icon: "checkmark.seal.fill", tint: .green)
                    }
                    .padding(.horizontal)

                    weeklyChartCard
                        .padding(.horizontal)

                    recentSessionsCard
                        .padding(.horizontal)
                }
                .padding(.top, 8)
                .padding(.bottom, 20)
            }
            .background(Color(.systemGroupedBackground))
            .ttsMiniPlayerBottomInset()
            .navigationTitle("统计")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func statCard(title: String, value: String, unit: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: icon)
                    .foregroundStyle(tint)
            }

            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(unit)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var weeklyChartCard: some View {
        let data = last7DaysData
        let maxMinutes = max(30, data.map(\.minutes).max() ?? 30)

        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("近 7 天阅读趋势")
                    .font(.headline)
                Spacer()
                Text("单位：分钟")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .bottom, spacing: 12) {
                ForEach(Array(data.enumerated()), id: \.offset) { _, item in
                    VStack(spacing: 6) {
                        Text(item.minutes > 0 ? "\(item.minutes)" : "")
                            .font(.system(size: 10, design: .rounded).monospacedDigit())
                            .foregroundStyle(.secondary)

                        let heightRatio = CGFloat(item.minutes) / CGFloat(maxMinutes)
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(item.label == "今天" ? Color.accentColor : Color.primary.opacity(0.22))
                            .frame(height: max(6, heightRatio * 110))

                        Text(item.label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 150, alignment: .bottom)
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private struct AggregatedBookSession: Identifiable {
        let id: String
        let bookTitle: String
        let totalSeconds: Int
        let latestAt: Date
    }

    private var aggregatedSessions: [AggregatedBookSession] {
        var grouped: [String: (title: String, seconds: Int, latest: Date)] = [:]
        for s in sessions {
            let trimmedTitle = s.bookTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = trimmedTitle.isEmpty ? s.bookId.uuidString : trimmedTitle.lowercased()
            if let existing = grouped[key] {
                grouped[key] = (existing.title, existing.seconds + s.durationSeconds, max(existing.latest, s.startedAt))
            } else {
                grouped[key] = (trimmedTitle.isEmpty ? "未命名书籍" : trimmedTitle, s.durationSeconds, s.startedAt)
            }
        }
        return grouped.map {
            AggregatedBookSession(id: $0.key, bookTitle: $0.value.title, totalSeconds: $0.value.seconds, latestAt: $0.value.latest)
        }
        .sorted { $0.latestAt > $1.latestAt }
    }

    private var recentSessionsCard: some View {
        let items = Array(aggregatedSessions.prefix(5))
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("最近阅读记录")
                    .font(.headline)
                Spacer()
                if aggregatedSessions.count > 5 {
                    Text("最近 5 本")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if items.isEmpty {
                Text("打开一本书开始阅读后，这里会自动记录你的阅读时长。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                ForEach(items) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.bookTitle)
                                .font(.subheadline.weight(.medium))
                            Text(item.latestAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(formatDuration(item.totalSeconds))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)

                        Button(role: .destructive) {
                            deleteSessions(forKey: item.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.leading, 6)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 6)
                    .swipeActions(edge: .trailing) {
                        Button("删除", role: .destructive) {
                            deleteSessions(forKey: item.id)
                        }
                    }
                    if item.id != items.last?.id {
                        Divider()
                    }
                }
            }
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func deleteSessions(forKey key: String) {
        for s in sessions {
            let trimmedTitle = s.bookTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let sKey = trimmedTitle.isEmpty ? s.bookId.uuidString : trimmedTitle.lowercased()
            if sKey == key {
                modelContext.delete(s)
            }
        }
        try? modelContext.save()
    }

    private func formatDuration(_ seconds: Int) -> String {
        if seconds < 60 {
            return "\(seconds) 秒"
        }
        let mins = seconds / 60
        if mins < 60 {
            return "\(mins) 分钟"
        }
        let hours = mins / 60
        let remMins = mins % 60
        return remMins == 0 ? "\(hours) 小时" : "\(hours) 小时 \(remMins) 分钟"
    }
}

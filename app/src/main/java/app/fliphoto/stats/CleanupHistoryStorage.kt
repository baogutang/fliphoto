package app.fliphoto.stats

import org.json.JSONObject
import java.time.YearMonth

internal const val CleanupHistoryKey = "cleanup_history_json"
private const val HistoryVersion = 1

internal fun decodeCleanupHistory(raw: String?): Map<YearMonth, CleanedMonth> {
    if (raw == null) return emptyMap()
    return runCatching {
        val root = JSONObject(raw)
        if (root.optInt("version") != HistoryVersion) return emptyMap()
        val months = root.getJSONObject("months")
        buildMap {
            for (key in months.keys()) {
                val month = runCatching { YearMonth.parse(key) }.getOrNull() ?: continue
                val row = months.optJSONObject(key) ?: continue
                val count = row.optLong("count")
                val bytes = row.optLong("bytes")
                if (count > 0 && bytes >= 0) put(month, CleanedMonth(count, bytes))
            }
        }
    }.getOrDefault(emptyMap())
}

internal fun encodeCleanupHistory(history: Map<YearMonth, CleanedMonth>): String {
    val months = JSONObject()
    for ((month, value) in history) {
        months.put(month.toString(), JSONObject().put("count", value.count).put("bytes", value.bytes))
    }
    return JSONObject().put("version", HistoryVersion).put("months", months).toString()
}

package app.fliphoto.stats

import org.json.JSONArray
import org.json.JSONObject
import java.time.YearMonth

internal const val CleanupHistoryKey = "cleanup_history_json"
private const val LegacyHistoryVersion = 1
private const val HistoryVersion = 2

internal fun decodeCleanupHistoryState(raw: String?): CleanupHistoryState {
    if (raw == null) return CleanupHistoryState()
    return runCatching {
        val root = JSONObject(raw)
        val version = root.optInt("version")
        if (version != LegacyHistoryVersion && version != HistoryVersion) return CleanupHistoryState()
        val monthsObj = root.optJSONObject("months")
        val months = if (monthsObj == null) {
            emptyMap()
        } else {
            buildMap {
                for (key in monthsObj.keys()) {
                    val month = runCatching { YearMonth.parse(key) }.getOrNull() ?: continue
                    val row = monthsObj.optJSONObject(key) ?: continue
                    val count = row.optLong("count")
                    val bytes = row.optLong("bytes")
                    if (count > 0 && bytes >= 0) put(month, CleanedMonth(count, bytes))
                }
            }
        }
        val recordedArr = root.optJSONArray("recorded")
        val recordedKeys = if (recordedArr == null) {
            emptySet()
        } else {
            buildSet {
                for (i in 0 until recordedArr.length()) {
                    val entry = recordedArr.optString(i, "")
                    if (entry.isNotEmpty()) add(entry)
                }
            }
        }
        CleanupHistoryState(months = months, recordedKeys = recordedKeys)
    }.getOrDefault(CleanupHistoryState())
}

internal fun encodeCleanupHistoryState(state: CleanupHistoryState): String {
    val months = JSONObject()
    for ((month, value) in state.months) {
        months.put(month.toString(), JSONObject().put("count", value.count).put("bytes", value.bytes))
    }
    val recorded = JSONArray()
    for (key in state.recordedKeys) recorded.put(key)
    return JSONObject()
        .put("version", HistoryVersion)
        .put("months", months)
        .put("recorded", recorded)
        .toString()
}

internal fun decodeCleanupHistory(raw: String?): Map<YearMonth, CleanedMonth> =
    decodeCleanupHistoryState(raw).months

internal fun encodeCleanupHistory(history: Map<YearMonth, CleanedMonth>): String =
    encodeCleanupHistoryState(CleanupHistoryState(months = history))

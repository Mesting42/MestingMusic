package com.mesting.music

/** Shared delivery policy for live messages and scheduled polls. The caller
 * owns account validation and the synchronized durable transaction. */
internal object MusicNoticeDelivery {
    data class Plan(
        val remembered: List<String>,
        val alerts: List<List<Map<*, *>>>,
    )

    fun plan(
        previous: List<String>,
        observed: List<Map<*, *>>,
        candidates: List<Map<*, *>>,
    ): Plan {
        val seen = previous.toSet()
        val valid = observed.filter { event ->
            val id = event["id"] as? String
            id != null && id.isNotEmpty() && id.length <= 240
        }.associateBy { it["id"] as String }
        val fresh = candidates.mapNotNull { event ->
            val id = event["id"] as? String
            if (id == null || id in seen) null else valid[id]
        }.distinctBy { it["id"] }
        // Group private messages by their exact conversation, allowing two
        // different friends to retain separate actionable notifications.
        val groups = fresh.groupBy { event ->
            val kind = event["kind"] as? String ?: ""
            val target = event["target"] as? Map<*, *>
            val conversation = if (kind == "privateMessage") {
                target?.get("tag") ?: target?.get("id") ?: event["peer"] ?: ""
            } else ""
            "$kind|$conversation"
        }
        return Plan(
            remembered = (valid.keys + previous).distinct().take(1000),
            alerts = groups.values.toList(),
        )
    }
}

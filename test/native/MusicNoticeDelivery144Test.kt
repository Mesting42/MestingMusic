package com.mesting.music

private fun event(id: String, peer: String = "8") = mapOf(
    "id" to id,
    "kind" to "privateMessage",
    "peer" to peer,
    "target" to mapOf("tag" to "chat:${peer}_42", "id" to peer),
)

/** Exercises the production native policy without Android or credentials. */
fun main() {
    val first = event("message:9001")
    val second = event("message:9002")
    val other = event("message:9003", "9")
    val live = MusicNoticeDelivery.plan(emptyList(), listOf(first), listOf(first))
    check(live.alerts.single().single()["id"] == "message:9001")
    val polled = MusicNoticeDelivery.plan(live.remembered, listOf(first, second), listOf(first, second))
    check(polled.alerts.single().single()["id"] == "message:9002")
    val redelivered = MusicNoticeDelivery.plan(polled.remembered, listOf(first, second), listOf(second))
    check(redelivered.alerts.isEmpty())
    val separate = MusicNoticeDelivery.plan(emptyList(), listOf(first, second, other), listOf(first, second, other))
    check(separate.alerts.map { it.size }.sorted() == listOf(1, 2))
    val baseline = MusicNoticeDelivery.plan(emptyList(), listOf(first), emptyList())
    check(baseline.alerts.isEmpty())
    check(MusicNoticeDelivery.plan(baseline.remembered, listOf(first), listOf(first)).alerts.isEmpty())
    check(MusicNoticeDelivery.plan(emptyList(), listOf(first), listOf(other)).alerts.isEmpty())
    check(MusicNoticeDelivery.plan(emptyList(), List(1200) { event("message:$it") }, emptyList()).remembered.size == 1000)
    println("8 native notification delivery checks passed")
}

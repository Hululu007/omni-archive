package dev.omniarchive.omni_archive

/** Resolution-preserving refresh rate selection matching Wenku8_Flutter. */
internal object RefreshRatePolicy {
    data class Mode(val id: Int, val width: Int, val height: Int, val rate: Float)
    data class Preference(val modeId: Int, val rate: Float)

    /**
     * - `target == 0f`: Auto high refresh rate (fastest mode at current resolution)
     * - `target == -1f`: System default scheduling (no explicit vote)
     * - `target > 0f`: Prefer highest mode at current resolution <= target + 0.5Hz
     */
    fun select(sdk: Int, current: Mode, modes: List<Mode>, target: Float = 0f): Preference? {
        if (target == -1f) return Preference(0, 0f)
        val available = modes.asSequence()
            .filter { it.width == current.width && it.height == current.height }
            .filter { it.rate.isFinite() && it.rate > 0f }
            .toList()
        val eligible = if (target > 0f) {
            available.filter { it.rate <= target + 0.5f }
                .ifEmpty { available.minByOrNull { it.rate }?.let { listOf(it) } ?: emptyList() }
        } else {
            available
        }
        val fastest = eligible.asSequence()
            .maxWithOrNull(compareBy<Mode> { it.rate }.thenBy { it.id == current.id })
            ?: return null
        // Before API 34 a rate-only window preference applies to the DEFAULT resolution.
        return Preference(if (sdk >= 34) 0 else fastest.id, fastest.rate)
    }

    fun rates(current: Mode, modes: List<Mode>): List<Float> = modes
        .filter {
            it.width == current.width &&
                it.height == current.height &&
                it.rate.isFinite() &&
                it.rate > 0f
        }
        .map { it.rate }
        .sorted()
        .fold(mutableListOf<Float>()) { acc, rate ->
            if (acc.none { kotlin.math.abs(it - rate) < 0.5f }) acc.add(rate)
            acc
        }
}

/** One vote per live surface/rate, avoiding redundant per-frame surface votes. */
internal class SurfaceRateVote {
    private var applied: Float? = null

    fun apply(rate: Float, valid: Boolean, submit: (Float) -> Unit): Boolean {
        if (!valid) {
            applied = null
            return false
        }
        if (applied == rate) return false
        submit(rate)
        applied = rate
        return true
    }

    fun invalidate() {
        applied = null
    }
}

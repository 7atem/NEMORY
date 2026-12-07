package com.vaultbrain.feature.capture.share

/**
 * Outcome of validating an incoming share before it is shown to the user.
 */
sealed class ShareValidationResult {
    data class Valid(val share: IncomingShare) : ShareValidationResult()
    /**
     * [reason] is a developer diagnostic (logged, never shown); [messageRes] is the localized,
     * user-facing explanation.
     */
    data class Invalid(
        val reason: String,
        @androidx.annotation.StringRes val messageRes: Int = com.vaultbrain.feature.capture.R.string.share_error_generic
    ) : ShareValidationResult()
}

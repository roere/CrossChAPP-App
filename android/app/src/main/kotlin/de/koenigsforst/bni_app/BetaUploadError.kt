package de.koenigsforst.bni_app

import org.json.JSONObject

/** Fixed codes only. Error messages, headers and response bodies are never retained. */
internal object BetaUploadError {
    fun code(reply:JSONObject):Int {
        val detail=reply.opt("diagnosticReason")
        if((detail is Int || detail is Long) && (detail as Number).toLong() in 5L..8L)return detail.toInt()
        return when(reply.optString("error")){
            "app_invalid_parameters"->1
            "app_request_too_large"->2
            "app_invalid_json"->3
            "app_unsupported_media_type","app_content_type_required"->4
            else->0
        }
    }
}

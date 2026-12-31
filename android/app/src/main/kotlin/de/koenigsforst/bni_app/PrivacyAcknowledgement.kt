package de.koenigsforst.bni_app

import org.json.JSONObject

/** Fixed notice identity. A legacy true beta preference is not an explicit choice. */
internal object PrivacyAcknowledgement {
    const val POLICY_ID="crosschapp-privacy-2026-12-31-v1"
    fun valid(account:String,receipt:JSONObject?):Boolean = receipt!=null &&
        receipt.opt("account_id")==account && receipt.opt("policy_id")==POLICY_ID &&
        receipt.opt("purpose")=="notice" && receipt.opt("enabled")==true &&
        receipt.optString("document_sha256").matches(Regex("[a-f0-9]{64}")) &&
        receipt.optString("language").matches(Regex("[a-z]{2,3}(?:-[A-Za-z0-9]{2,8}){0,2}")) &&
        receipt.optString("confirmed_at").matches(Regex("[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\\.[0-9]{1,6})?Z"))
}

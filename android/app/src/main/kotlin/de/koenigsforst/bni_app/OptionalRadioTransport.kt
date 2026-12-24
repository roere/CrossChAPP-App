package de.koenigsforst.bni_app

/** Optional SDKs have no ownership of accounts, identity or application messages. */
internal interface OptionalRadioTransport : AutoCloseable { fun reconcile() }

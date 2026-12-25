package com.medvault.app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.drinkless.tdlib.Client
import org.drinkless.tdlib.TdApi
import java.nio.ByteBuffer
import java.security.KeyStore
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.CopyOnWriteArraySet
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

/**
 * Owns one TDLib client and the Telegram authorization lifecycle.
 *
 * Exposes hot [StateFlow] streams so multiple screens and workers can observe
 * auth state concurrently without clobbering each other's listeners or leaking
 * Activity references.
 *
 * The TDLib database encryption key is encrypted at rest with an Android
 * Keystore AES-GCM key. Telegram account credentials are never sent to MedVault.
 */
class TelegramAuthManager private constructor(context: Context) {
    sealed class State {
        data object Starting : State()
        data object WaitingForPhone : State()
        data object WaitingForCode : State()
        data object WaitingForPassword : State()
        data class Ready(val userId: Long) : State()
        data class Failed(val message: String) : State()
        data object Closed : State()
    }

    companion object {
        private const val MAX_PENDING_REQUESTS = 128

        @Volatile private var sharedInstance: TelegramAuthManager? = null

        fun getInstance(context: Context): TelegramAuthManager =
            sharedInstance ?: synchronized(this) {
                sharedInstance ?: TelegramAuthManager(context.applicationContext).also {
                    sharedInstance = it
                }
            }
    }

    private val mutableState = MutableStateFlow<State>(State.Starting)
    val state: StateFlow<State> = mutableState.asStateFlow()

    private val mutableAuthError = MutableStateFlow<String?>(null)
    val authError: StateFlow<String?> = mutableAuthError.asStateFlow()

    val currentState: State
        get() = mutableState.value

    private val appContext = context.applicationContext
    private val prefs = appContext.getSharedPreferences("telegram_tdlib", Context.MODE_PRIVATE)
    private val databaseDirectory = appContext.getDir("telegram-db", Context.MODE_PRIVATE).absolutePath
    private val filesDirectory = appContext.getDir("telegram-files", Context.MODE_PRIVATE).absolutePath
    @Volatile private var client: Client? = null
    @Volatile private var isClosing: Boolean = false
    private val updateListeners = CopyOnWriteArraySet<(TdApi.Object) -> Unit>()
    private val pendingRequests = ConcurrentLinkedQueue<Pair<TdApi.Function<*>, (TdApi.Object) -> Unit>>()

    private fun drainPendingRequests() {
        val active = client ?: return
        while (currentState is State.Ready) {
            val pending = pendingRequests.poll() ?: break
            active.send(pending.first) { result -> pending.second(result) }
        }
    }

    private fun failPendingRequests(message: String) {
        while (true) {
            val pending = pendingRequests.poll() ?: break
            pending.second(TdApi.Error(503, message))
        }
    }

    fun clearError() {
        mutableAuthError.value = null
    }

    fun addUpdateListener(listener: (TdApi.Object) -> Unit) {
        updateListeners.add(listener)
    }

    fun removeUpdateListener(listener: (TdApi.Object) -> Unit) {
        updateListeners.remove(listener)
    }

    /**
     * Sends non-authentication TDLib work (media ranges, metadata, etc.).
     * Errors from these requests reach their caller only; they must not
     * change the Telegram login state to Failed.
     */
    fun sendRequest(request: TdApi.Function<*>, callback: (TdApi.Object) -> Unit) {
        val active = client
        if (active != null && currentState is State.Ready && !isClosing) {
            active.send(request) { result -> callback(result) }
            return
        }
        when (val snapshot = currentState) {
            State.Starting, State.WaitingForPhone, State.WaitingForCode, State.WaitingForPassword -> {
                if (pendingRequests.size >= MAX_PENDING_REQUESTS) {
                    callback(TdApi.Error(503, "Too many queued requests while connecting. Retry shortly."))
                } else {
                    pendingRequests.add(request to callback)
                }
            }
            is State.Failed -> callback(TdApi.Error(503, snapshot.message))
            State.Closed -> callback(TdApi.Error(503, "Library connection is closed. Reconnect and retry."))
            is State.Ready -> callback(TdApi.Error(503, "Library connection is not ready. Retry this request."))
        }
    }

    @Synchronized
    fun start() {
        // The manager is process-wide. Navigating away from Settings must not
        // create another TDLib client against the database already in use.
        if (isClosing) return
        val existingClient = client
        if (existingClient != null && currentState !is State.Closed && currentState !is State.Failed) {
            return
        }
        if (existingClient != null && currentState is State.Failed) {
            mutableAuthError.value = null
            // Keep existing client alive only if it wasn't closed; otherwise recreate.
            return
        }
        if (BuildConfig.TELEGRAM_API_ID <= 0 || BuildConfig.TELEGRAM_API_HASH.isBlank()) {
            publish(State.Failed("Telegram API credentials are missing from this build."))
            return
        }
        mutableAuthError.value = null
        publish(State.Starting)
        try {
            val tdClient = TelegramTdLib.createClient(::onUpdate)
            client = tdClient
            // Parameters are sent when TDLib emits WaitTdlibParameters.
        } catch (error: Throwable) {
            // Catch UnsatisfiedLinkError (an Error, not Exception) if libtdjni fails to load.
            client = null
            publish(State.Failed(error.message ?: "Could not start Telegram."))
        }
    }

    fun submitPhoneNumber(phoneNumber: String) {
        val normalized = phoneNumber.trim()
        if (!normalized.matches(Regex("^\\+[1-9][0-9]{7,14}$"))) {
            mutableAuthError.value = "Enter a valid phone number with country code, e.g. +919876543210."
            return
        }
        mutableAuthError.value = null
        sendAuth(TdApi.SetAuthenticationPhoneNumber(normalized, null))
    }

    fun submitCode(code: String) {
        val normalized = code.trim()
        if (normalized.isBlank()) {
            mutableAuthError.value = "Enter the Telegram login code."
            return
        }
        mutableAuthError.value = null
        sendAuth(TdApi.CheckAuthenticationCode(normalized))
    }

    fun submitPassword(password: String) {
        if (password.isBlank()) {
            mutableAuthError.value = "Enter your Telegram two-step verification password."
            return
        }
        mutableAuthError.value = null
        sendAuth(TdApi.CheckAuthenticationPassword(password))
    }

    @Synchronized
    fun logout() {
        val active = client
        if (active == null) {
            publish(State.Closed)
            return
        }
        isClosing = true
        mutableAuthError.value = null
        publish(State.Starting)
        active.send(TdApi.LogOut()) { result ->
            if (result is TdApi.Error) {
                isClosing = false
                mutableAuthError.value = result.message
            }
        }
    }

    @Synchronized
    fun close() {
        val active = client
        if (active == null) {
            isClosing = false
            publish(State.Closed)
            return
        }
        if (isClosing) return
        isClosing = true
        active.send(TdApi.Close()) {
            // Wait for AuthorizationStateClosed to clear client safely.
        }
    }

    private fun sendAuth(request: TdApi.Function<*>, callback: (TdApi.Object) -> Unit = {}) {
        val active = client
        if (active == null) {
            publish(State.Failed("Telegram client is not running."))
            return
        }
        active.send(request) { result ->
            if (result is TdApi.Error) {
                TelegramTdLibGuard.recordErrorIfFloodWait(result)
                // Keep the user on the current auth step (Phone/Code/Password) instead of trapping them.
                val step = currentState
                if (step is State.WaitingForPhone || step is State.WaitingForCode || step is State.WaitingForPassword) {
                    mutableAuthError.value = result.message
                } else {
                    publish(State.Failed(result.message))
                }
            } else {
                TelegramTdLibGuard.recordSuccess()
            }
            callback(result)
        }
    }

    private fun sendTdlibParameters() {
        val key = try {
            databaseEncryptionKey()
        } catch (error: Exception) {
            publish(State.Failed("Could not unlock secure local database: ${error.message ?: "Keystore error"}"))
            return
        }
        val parameters = TdApi.SetTdlibParameters(
            false, databaseDirectory, filesDirectory, key,
            true, true, true, false,
            BuildConfig.TELEGRAM_API_ID, BuildConfig.TELEGRAM_API_HASH,
            "en", android.os.Build.MODEL ?: "Android",
            android.os.Build.VERSION.RELEASE ?: "Android", "1.0"
        )
        sendAuth(parameters)
    }

    private fun onUpdate(update: TdApi.Object) {
        updateListeners.forEach { listener -> runCatching { listener(update) } }
        if (update !is TdApi.UpdateAuthorizationState) return
        when (update.authorizationState) {
            is TdApi.AuthorizationStateWaitTdlibParameters -> sendTdlibParameters()
            is TdApi.AuthorizationStateWaitPhoneNumber -> {
                mutableAuthError.value = null
                publish(State.WaitingForPhone)
            }
            is TdApi.AuthorizationStateWaitCode -> {
                mutableAuthError.value = null
                publish(State.WaitingForCode)
            }
            is TdApi.AuthorizationStateWaitPassword -> {
                mutableAuthError.value = null
                publish(State.WaitingForPassword)
            }
            is TdApi.AuthorizationStateWaitOtherDeviceConfirmation -> {
                mutableAuthError.value = "Approve this sign-in from another Telegram device, or restart with phone login."
                publish(State.WaitingForPhone)
            }
            is TdApi.AuthorizationStateReady -> {
                mutableAuthError.value = null
                sendAuth(TdApi.GetMe()) { result ->
                    if (result is TdApi.User) {
                        publish(State.Ready(result.id))
                        drainPendingRequests()
                    } else if (result is TdApi.Error) {
                        failPendingRequests(result.message)
                    }
                }
            }
            is TdApi.AuthorizationStateLoggingOut -> publish(State.Starting)
            is TdApi.AuthorizationStateClosing -> publish(State.Starting)
            is TdApi.AuthorizationStateClosed -> {
                synchronized(this) {
                    client = null
                    isClosing = false
                }
                failPendingRequests("Library connection closed.")
                publish(State.Closed)
            }
            else -> Unit
        }
    }

    private fun databaseEncryptionKey(): ByteArray {
        val encrypted = prefs.getString("database_key", null)
        if (encrypted != null) {
            val packed = Base64.decode(encrypted, Base64.NO_WRAP)
            val buffer = ByteBuffer.wrap(packed)
            val nonceSize = buffer.int
            val nonce = ByteArray(nonceSize).also(buffer::get)
            val ciphertext = ByteArray(buffer.remaining()).also(buffer::get)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, keystoreKey(), javax.crypto.spec.GCMParameterSpec(128, nonce))
            return cipher.doFinal(ciphertext)
        }

        val raw = ByteArray(32).also { java.security.SecureRandom().nextBytes(it) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, keystoreKey())
        val encryptedBytes = cipher.doFinal(raw)
        val nonce = cipher.iv
        val packed = ByteBuffer.allocate(4 + nonce.size + encryptedBytes.size)
            .putInt(nonce.size).put(nonce).put(encryptedBytes).array()
        prefs.edit().putString("database_key", Base64.encodeToString(packed, Base64.NO_WRAP)).apply()
        return raw
    }

    private fun keystoreKey(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val alias = "MedVaultTelegramDatabaseKey"
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                alias,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            ).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setRandomizedEncryptionRequired(true)
                .build()
        )
        return generator.generateKey()
    }

    private fun publish(state: State) {
        mutableState.value = state
    }
}

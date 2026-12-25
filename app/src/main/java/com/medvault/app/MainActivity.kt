package com.medvault.app

import android.Manifest
import android.accounts.Account
import android.app.Activity
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.content.pm.PackageManager
import android.graphics.drawable.Icon as AndroidIcon
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.media.AudioManager
import android.util.Rational
import android.widget.Toast
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import androidx.activity.compose.BackHandler
import androidx.activity.compose.PredictiveBackHandler
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.togetherWith
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.animation.scaleIn
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalContext
import android.graphics.BitmapFactory
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as gridItems
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.livedata.observeAsState
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.ui.PlayerView
import coil.compose.AsyncImage
import org.drinkless.tdlib.TdApi
import androidx.work.WorkInfo
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.common.api.Scope
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import androidx.lifecycle.lifecycleScope
import androidx.compose.runtime.collectAsState
import kotlinx.coroutines.flow.collect
import java.util.concurrent.Executors

private val AppBg = MedVaultIOS.bgCanvas
private val AppPanel = MedVaultIOS.bgSurfacePrimary
private val AppAccent = MedVaultIOS.accentPrimary
private val AppMuted = MedVaultIOS.textSecondary

private const val DRIVE_SCOPE =
    "https://www.googleapis.com/auth/drive.readonly"

private const val DRIVE_APPDATA_SCOPE =
    "https://www.googleapis.com/auth/drive.appdata"
private const val DRIVE_EMAIL_SCOPE =
    "https://www.googleapis.com/auth/userinfo.email"

private const val AUTH_REQUEST_CODE = 7001
private const val FOLDER_MIME =
    "application/vnd.google-apps.folder"

private const val DOWNLOAD_TAG_PREFIX = "medvault_download_"

class MainActivity : ComponentActivity() {
    private lateinit var launchFlowViewModel: MedVaultLaunchFlowViewModel

    private val io = Executors.newSingleThreadExecutor()

    private lateinit var historySync: WatchHistorySync
    private lateinit var downloadRepository: DownloadRepository

    private var accessToken by mutableStateOf<String?>(null)
    // Activity context is unavailable during property initialization.
    // Load account state in onCreate after Android attaches the Activity.
    private var activeAccountId by mutableStateOf("default")
    private var activeAccountEmail by mutableStateOf("Google Drive")
    private var currentSharedDriveId by mutableStateOf<String?>(null)
    private var connected by mutableStateOf(false)
    private var authBusy by mutableStateOf(false)
    private var loading by mutableStateOf(false)
    private var status by mutableStateOf("Checking Google Drive access…")

    private val driveItems = mutableStateListOf<DriveItem>()
    private val folderStack = mutableStateListOf<FolderLocation>()
    private val watchRecords = mutableStateMapOf<String, WatchRecord>()
    private val telegramWatchRecords = mutableStateMapOf<String, WatchRecord>()

    private var folderId by mutableStateOf("root")
    private var folderName by mutableStateOf("My Drive")
    private var driveSearchActive by mutableStateOf(false)
    private var folderIdBeforeSearch = "root"
    private var folderNameBeforeSearch = "My Drive"
    private var selectedVideo by mutableStateOf<DriveItem?>(null)
    private var selectedTelegramLecture by mutableStateOf<TelegramLecture?>(null)
    private var selectedPdfFile by mutableStateOf<File?>(null)
    private var selectedPdfTitle by mutableStateOf("Document")
    private var selectedPdfInitialPage by mutableStateOf<Int?>(null)
    private var pdfReturnScreen by mutableStateOf("qbank")
    private var pendingSeekOverrideMs: Long? = null
    private var screen by mutableStateOf("home")
    private var libraryLockReturnScreen by mutableStateOf("settings")
    private var playerReturnScreen by mutableStateOf("videos")
    private var telegramProgressRevision by mutableIntStateOf(0)
    private var accountMenu by mutableStateOf(false)
    private var pipMode by mutableStateOf(false)
    private var fullscreen by mutableStateOf(false)
    private var miniPlayerVisible by mutableStateOf(false)

    private var player: ExoPlayer? = null
    private var requestSerial = 0
    private var pendingDownload by mutableStateOf<DriveItem?>(null)

    private val notificationPermissionLauncher =
        registerForActivityResult(
            ActivityResultContracts.RequestPermission()
        ) { granted ->
            val file = pendingDownload
            pendingDownload = null

            if (file != null) {
                // Android may deny notification permission.
                // WorkManager can still run its foreground worker.
                enqueueDownload(file)
            }
        }

    private fun applyImmersiveMode() {
        if (isInPictureInPictureMode) return

        // Keep immersive content below the camera punch-hole/notch.
        // System bars remain hidden; only the display cutout is respected.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
                } else {
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                }
            }
        }

        WindowCompat.setDecorFitsSystemWindows(window, false)
        WindowInsetsControllerCompat(window, window.decorView).apply {
            systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            if (fullscreen) {
                hide(WindowInsetsCompat.Type.systemBars())
            } else {
                show(WindowInsetsCompat.Type.systemBars())
            }
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) applyImmersiveMode()
    }

    override fun onResume() {
        super.onResume()
        applyImmersiveMode()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
        )
        WindowCompat.setDecorFitsSystemWindows(window, false)
        applyImmersiveMode()
        TelegramLibraryRepository.warmDiskCacheIfNeeded(this)
        ContextCompat.registerReceiver(
            this,
            pipActionReceiver,
            IntentFilter().apply {
                addAction(ACTION_PIP_REWIND)
                addAction(ACTION_PIP_PLAY_PAUSE)
                addAction(ACTION_PIP_FORWARD)
            },
            ContextCompat.RECEIVER_NOT_EXPORTED
        )

        activeAccountId = DriveTokenVault.getActiveAccountId(this) ?: "default"
        activeAccountEmail = DriveTokenVault.accounts(this)
            .firstOrNull { it.id == activeAccountId }?.email ?: "Google Drive"

        historySync = WatchHistorySync(this)
        getSharedPreferences("telegram_watch_history", MODE_PRIVATE).all.forEach { (id, value) ->
            val json = runCatching { JSONObject(value as? String ?: return@forEach) }.getOrNull() ?: return@forEach
            telegramWatchRecords[id] = WatchRecord(
                fileId = id,
                name = json.optString("name"),
                positionMs = json.optLong("positionMs"),
                durationMs = json.optLong("durationMs"),
                updatedAt = json.optLong("updatedAt"),
                completed = json.optBoolean("completed"),
                accountId = "telegram-local"
            )
        }
        downloadRepository = DownloadRepository(this)
        launchFlowViewModel = ViewModelProvider(this)[MedVaultLaunchFlowViewModel::class.java]
        launchFlowViewModel.initialize(
            getSharedPreferences("medvault_profile", MODE_PRIVATE),
            DriveTokenVault.accounts(this).isNotEmpty()
        )
        ContentFeedScheduler.schedule(this)

        io.execute {
            try {
                val saved = historySync.loadLocal()

                runOnUiThread {
                    watchRecords.clear()
                    watchRecords.putAll(saved)
                }
            } catch (_: Exception) {
                runOnUiThread {
                    status = "Could not read local watch history."
                }
            }
        }

        setContent {
            val downloadWorkItems by
                downloadRepository.observeAll()
                    .observeAsState(initial = emptyList())
            val activeDownloads by downloadRepository.activeDownloads.collectAsState()
            val activePdfDownloads by TelegramPdfStore.activeDownloads.collectAsState()
            val allActiveDownloads = activeDownloads + activePdfDownloads

            var downloadedLectures by remember {
                mutableStateOf(DownloadStore.getAll(this@MainActivity))
            }
            var pausedDownloadIds by remember {
                mutableStateOf(DownloadRepository.pausedIds(this@MainActivity))
            }
            var showBrandSplash by remember { mutableStateOf(true) }
            val editionPrefs = remember { getSharedPreferences("medvault_app_settings", MODE_PRIVATE) }
            var activeEdition by remember {
                mutableStateOf(
                    when (editionPrefs.getString("active_edition", "M")) {
                        "P" -> MedVaultEdition.P
                        "U" -> MedVaultEdition.U
                        else -> MedVaultEdition.M
                    }
                )
            }

            LaunchedEffect(Unit) {
                kotlinx.coroutines.delay(1650L)
                showBrandSplash = false
            }
            LaunchedEffect(screen, fullscreen) {
                applyImmersiveMode()
            }

            LaunchedEffect(downloadWorkItems) {
                downloadedLectures =
                    DownloadStore.getAll(this@MainActivity)

                val expiredDownload = downloadWorkItems.firstOrNull { work ->
                    work.state == WorkInfo.State.FAILED &&
                        work.outputData.getString("error")
                            ?.contains("Google access expired", ignoreCase = true) == true
                }

                if (expiredDownload != null) {
                    val expiredAccountId = accountIdForWork(expiredDownload)
                    try {
                        DriveTokenVault.clear(applicationContext, expiredAccountId)
                    } catch (_: Exception) {
                    }
                    if (expiredAccountId == activeAccountId) {
                        accessToken = null
                        connected = false
                        status = "Google access expired. Reconnect this Google account before retrying downloads."
                    }
                }
            }

            val liquidToastController = remember { LiquidToastController() }
            androidx.compose.runtime.CompositionLocalProvider(LocalLiquidToast provides liquidToastController) {
            MaterialTheme(
                colorScheme = darkColorScheme(
                    background = AppBg,
                    surface = AppPanel,
                    primary = AppAccent,
                    onBackground = Color.White,
                    onSurface = Color.White
                )
            ) {
                Box(
                    Modifier
                        .fillMaxSize()
                        .ambientObsidianCanvas()
                ) {
                MedVaultRoot(
                    showBrandSplash = showBrandSplash,
                    launchFlowActive = launchFlowViewModel.phase != "home",
                    connected = connected,
                    authBusy = authBusy,
                    loading = loading,
                    status = status,
                    items = driveItems.toList(),
                    folderName = folderName,
                    canGoBack = folderStack.isNotEmpty(),
                    selectedVideo = selectedVideo,
                    selectedTelegramLecture = selectedTelegramLecture,
                    screen = screen,
                    telegramProgressRevision = telegramProgressRevision,
                    activeEdition = activeEdition,
                    onEditionChange = { edition ->
                        activeEdition = edition
                        editionPrefs.edit().putString("active_edition", edition.name).apply()
                    },
                    activeAccountEmail = activeAccountEmail,
                    onOpenQBank = { screen = "qbank" },
                    onOpenOffline = { screen = "offline" },
                    onOpenStudySources = { libraryLockReturnScreen = screen; screen = "library_lock" },
                    onLibraryLockBack = { screen = libraryLockReturnScreen },
                    onUnlockLibrarySources = { screen = "study_sources" },
                    onOpenDailyDose = { screen = "daily_dose" },
                    onOpenUpdates = { screen = "updates" },
                    onOpenPractice = { screen = "practice" },
                    onOpenRapidRevision = { screen = "rapid_revision" },
                    onOpenNotes = { screen = "notes" },
                    onOpenBookmarks = { screen = "bookmarks" },
                    onOpenPlanner = { screen = "planner" },
                    onOpenSpotlight = { screen = "spotlight" },
                    selectedPdfFile = selectedPdfFile,
                    selectedPdfTitle = selectedPdfTitle,
                    selectedPdfInitialPage = selectedPdfInitialPage,
                    onOpenPdf = { file, title ->
                        if (screen != "pdf_viewer") pdfReturnScreen = screen
                        selectedPdfFile = file
                        selectedPdfTitle = title
                        selectedPdfInitialPage = null
                        screen = "pdf_viewer"
                    },
                    onOpenPdfAtPage = { file, title, initialPage ->
                        if (screen != "pdf_viewer") pdfReturnScreen = screen
                        selectedPdfFile = file
                        selectedPdfTitle = title
                        selectedPdfInitialPage = initialPage
                        screen = "pdf_viewer"
                    },
                    onOpenPdfExternal = { file, _ ->
                        try {
                            val uri = FileProvider.getUriForFile(this@MainActivity, "${BuildConfig.APPLICATION_ID}.fileprovider", file)
                            val viewIntent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "application/pdf")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivity(Intent.createChooser(viewIntent, "Open PDF with"))
                        } catch (error: Exception) {
                            liquidToastController.show("No external PDF viewer found", LiquidToastKind.WARNING)
                        }
                    },
                    onClosePdf = { selectedPdfFile = null; selectedPdfInitialPage = null; screen = pdfReturnScreen },
                    onOpenTelegram = { screen = "telegram" },
                    onOpenTelegramLibrary = { screen = "videos" },
                    onPlayTelegramLecture = { startTelegramVideo(it) },
                    onDownloadTelegramLecture = { enqueueTelegramDownload(it) },
                    onMarkTelegramComplete = { lecture, completed -> markTelegramLectureComplete(lecture, completed) },
                    onOpenLectureAt = { record, seekMs ->
                        pendingSeekOverrideMs = seekMs
                        reopenTelegramHistoryRecord(record)
                    },
                    onLocalImportChanged = { downloadedLectures = DownloadStore.getAll(this@MainActivity) },
                    onOpenSlideNotes = { screen = "lecture_notes" },
                    onSettings = { screen = "settings" },
                    onGoogleSettings = { screen = "google_settings" },
                    onTelegramSettings = { screen = "telegram_settings" },
                    onManageTelegramGroups = { libraryLockReturnScreen = screen; screen = "library_lock" },
                    accountMenu = accountMenu,
                    pipMode = pipMode,
                    fullscreen = fullscreen,
                    player = player,
                    miniPlayerVisible = miniPlayerVisible,
                    onMinimizePlayer = { saveCurrentProgress(); miniPlayerVisible = true; screen = playerReturnScreen },
                    onExpandMiniPlayer = { miniPlayerVisible = false; screen = "player" },
                    onCloseMiniPlayer = { saveCurrentProgress(); leavePlayer(); miniPlayerVisible = false },
                    history = (watchRecords.values + telegramWatchRecords.values).sortedByDescending { it.updatedAt },
                    downloadWorkItems = downloadWorkItems,
                    activeDownloads = allActiveDownloads,
                    downloadedLectures = downloadedLectures,
                    pausedDownloadIds = pausedDownloadIds,

                    onAccountMenu = { accountMenu = it },
                    onConnect = {
                        saveCurrentProgress()
                        accessToken?.let { syncHistory(it) }
                        authorizeDrive(true)
                    },
                    onDisconnect = { disconnectDrive() },

                    onBrowse = {
                        folderId = "root"
                        folderName = "My Drive"
                        currentSharedDriveId = null
                        folderStack.clear()
                        driveSearchActive = false
                        screen = "videos"
                        browseDrive()
                    },
                    onRawDrive = {
                        folderStack.clear()
                        folderId = "root"
                        folderName = "My Drive"
                        currentSharedDriveId = null
                        driveSearchActive = false
                        screen = "drive"
                        loadFolder("root")
                    },

                    onHome = {
                        saveCurrentProgress()
                        if (!miniPlayerVisible) leavePlayer()
                        screen = "home"
                    },
                    onPlayerBack = {
                        saveCurrentProgress()
                        leavePlayer()
                        screen = playerReturnScreen
                    },

                    onFolderBack = {
                        if (driveSearchActive) {
                            folderId = folderIdBeforeSearch
                            folderName = folderNameBeforeSearch
                            driveSearchActive = false
                            loadFolder(folderId)
                        } else goBackFolder()
                    },
                    onRefresh = {
                        if (driveSearchActive) {
                            folderName = folderNameBeforeSearch
                            loadFolder(folderIdBeforeSearch)
                        } else loadFolder(folderId)
                    },
                    onGlobalSearch = {
                        screen = "drive"
                        searchDrive(it)
                    },
                    onFolder = {
                        screen = "drive"
                        openFolder(it)
                    },
                    onFile = { openFile(it) },
                    onDownload = { requestDownload(it) },

                    onHistory = { screen = "history" },
                    onContinue = { screen = "continue" },
                    onDownloads = { screen = "downloads" },

                    onHistoryFile = { record ->
                        if (record.accountId == "telegram-local") {
                            // Telegram history stores the stable ID as chatId:topicId:messageId.
                            // A cold app launch may leave TDLib uninitialised, so never issue
                            // GetMessage until the process-wide client reaches AuthorizationStateReady.
                            val parts = record.fileId.split(":", limit = 3)
                            val chatId = parts.getOrNull(0)?.toLongOrNull()
                            val topicId = parts.getOrNull(1)?.toIntOrNull()
                            val messageId = parts.getOrNull(2)?.toLongOrNull()

                            if (chatId == null || topicId == null || messageId == null) {
                                Toast.makeText(
                                    this@MainActivity,
                                    "This lecture's saved reference is invalid.",
                                    Toast.LENGTH_LONG
                                ).show()
                            } else {
                                val manager = TelegramAuthManager.getInstance(this@MainActivity)
                                val requestStarted = java.util.concurrent.atomic.AtomicBoolean(false)
                                lifecycleScope.launch {
                                    manager.state.collect { state ->
                                        when (state) {
                                            is TelegramAuthManager.State.Ready -> {
                                                if (requestStarted.compareAndSet(false, true)) {
                                                    manager.sendRequest(TdApi.GetMessage(chatId, messageId)) { result ->
                                                        when (result) {
                                                            is TdApi.Message -> {
                                                                val lecture = TelegramLecture.fromMessage(chatId, topicId, result)
                                                                runOnUiThread {
                                                                    if (lecture != null) {
                                                                        startTelegramVideo(lecture)
                                                                    } else {
                                                                        Toast.makeText(
                                                                            this@MainActivity,
                                                                            "This saved lecture is no longer available.",
                                                                            Toast.LENGTH_LONG
                                                                        ).show()
                                                                    }
                                                                }
                                                            }
                                                            is TdApi.Error -> {
                                                                TelegramTdLibGuard.recordErrorIfFloodWait(result)
                                                                runOnUiThread {
                                                                    Toast.makeText(
                                                                        this@MainActivity,
                                                                        "Could not reopen lecture: ${result.message}",
                                                                        Toast.LENGTH_LONG
                                                                    ).show()
                                                                }
                                                            }
                                                            else -> runOnUiThread {
                                                                Toast.makeText(
                                                                    this@MainActivity,
                                                                    "Could not reopen this lecture.",
                                                                    Toast.LENGTH_LONG
                                                                ).show()
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                            is TelegramAuthManager.State.Failed -> {
                                                Toast.makeText(
                                                    this@MainActivity,
                                                    "Library service is unavailable: ${state.message}",
                                                    Toast.LENGTH_LONG
                                                ).show()
                                            }
                                            else -> Unit
                                        }
                                    }
                                }
                                manager.start()
                            }
                        } else {
                            openFile(DriveItem(record.fileId, record.name, "video/mp4", accountId = record.accountId))
                        }
                    },

                    onFullscreen = { toggleFullscreen() },
                    onPip = { enterPip() },

                    onProgress = { position, duration ->
                        saveProgress(position, duration)
                    },

                    onPauseDownload = { work ->
                        val fileId = work.tags.firstOrNull { it.startsWith(DOWNLOAD_TAG_PREFIX) }
                            ?.removePrefix(DOWNLOAD_TAG_PREFIX)
                        if (!fileId.isNullOrBlank()) {
                            downloadRepository.pause(work.id, fileId, accountIdForWork(work))
                            pausedDownloadIds = DownloadRepository.pausedIds(this@MainActivity)
                        }
                    },

                    onResumeDownload = { work ->
                        retryDownload(work)
                        pausedDownloadIds = DownloadRepository.pausedIds(this@MainActivity)
                    },

                    onCancelDownload = { work ->
                        val fileId = work.tags.firstOrNull { it.startsWith(DOWNLOAD_TAG_PREFIX) }
                            ?.removePrefix(DOWNLOAD_TAG_PREFIX)
                        if (!fileId.isNullOrBlank()) {
                            downloadRepository.cancel(work.id, fileId, accountIdForWork(work))
                            pausedDownloadIds = DownloadRepository.pausedIds(this@MainActivity)
                        }
                    },

                    onPauseResumeActiveDownload = { download ->
                        val work = download.workInfo
                        if (work == null) {
                            if (download.status == DownloadStatus.PAUSED) TelegramPdfStore.resume(download.fileId)
                            else TelegramPdfStore.pause(download.fileId)
                        } else if ("medvault_source_telegram" in work.tags) {
                            if (download.status == DownloadStatus.PAUSED) downloadRepository.resumeTelegram(download.fileId)
                            else downloadRepository.pauseTelegram(work, download.fileId)
                        } else {
                            if (download.status == DownloadStatus.PAUSED) {
                                retryDownload(work)
                            } else {
                                val fileId = work.tags.firstOrNull { it.startsWith(DOWNLOAD_TAG_PREFIX) }
                                    ?.removePrefix(DOWNLOAD_TAG_PREFIX)
                                if (!fileId.isNullOrBlank()) downloadRepository.pause(work.id, fileId, accountIdForWork(work))
                            }
                            pausedDownloadIds = DownloadRepository.pausedIds(this@MainActivity)
                        }
                    },

                    onCancelActiveDownload = { download ->
                        val work = download.workInfo
                        if (work == null) TelegramPdfStore.cancel(download.fileId)
                        else if ("medvault_source_telegram" in work.tags) {
                            downloadRepository.cancelTelegram(work, download.fileId)
                        } else {
                            val fileId = work.tags.firstOrNull { it.startsWith(DOWNLOAD_TAG_PREFIX) }
                                ?.removePrefix(DOWNLOAD_TAG_PREFIX)
                            if (!fileId.isNullOrBlank()) {
                                downloadRepository.cancel(work.id, fileId, accountIdForWork(work))
                                pausedDownloadIds = DownloadRepository.pausedIds(this@MainActivity)
                            }
                        }
                    },

                    onRetryDownload = { work ->
                        retryDownload(work)
                        pausedDownloadIds = DownloadRepository.pausedIds(this@MainActivity)
                    },

                    onPlayOffline = { lecture ->
                        startOfflineVideo(lecture)
                    },

                    onDeleteOffline = { lecture ->
                        deleteOfflineDownload(lecture)
                        downloadedLectures =
                            DownloadStore.getAll(this@MainActivity)
                    }
                )
                if (!showBrandSplash && launchFlowViewModel.phase != "home") {
                    MedVaultLaunchFlowScreen(
                        phase = launchFlowViewModel.phase,
                        displayName = launchFlowViewModel.displayName,
                        onWelcomeFinished = { launchFlowViewModel.phase = "profile" },
                        onProfileSaved = { name ->
                            launchFlowViewModel.saveProfile(
                                getSharedPreferences("medvault_profile", MODE_PRIVATE), name
                            )
                        },
                        onGreetingFinished = { launchFlowViewModel.phase = "home" }
                    )
                }
                AnimatedVisibility(
                    visible = showBrandSplash,
                    enter = fadeIn() + scaleIn(initialScale = 0.96f),
                    exit = fadeOut()
                ) {
                    MedVaultBrandSplash()
                }
                LiquidGlassToastHost(
                    controller = liquidToastController,
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .padding(bottom = 92.dp)
                        .navigationBarsPadding()
                )
                }
            }
            }
        }

        // Google Drive integration is dormant; no Google setup is launched.
    }

    // ---------------------------------------------------------
    // GOOGLE DRIVE AUTHORIZATION
    // ---------------------------------------------------------

    private fun authorizeDrive(forceAccountPicker: Boolean = false) {
        if (authBusy) return

        authBusy = true
        status = "Checking Google Drive access…"

        val request = AuthorizationRequest.builder()
            .setRequestedScopes(
                listOf(
                    Scope(DRIVE_SCOPE),
                    Scope(DRIVE_APPDATA_SCOPE),
                    Scope(DRIVE_EMAIL_SCOPE)
                )
            )
            .apply {
                if (forceAccountPicker) setPrompt(AuthorizationRequest.Prompt.SELECT_ACCOUNT)
                else if (activeAccountId != "default" && activeAccountId.contains("@")) {
                    setAccount(Account(activeAccountId, "com.google"))
                }
            }
            .build()

        Identity.getAuthorizationClient(this)
            .authorize(request)
            .addOnSuccessListener { result ->
                authBusy = false

                if (result.hasResolution()) {
                    try {
                        val pending = result.pendingIntent
                            ?: throw IllegalStateException(
                                "Google authorization prompt unavailable"
                            )

                        @Suppress("DEPRECATION")
                        startIntentSenderForResult(
                            pending.intentSender,
                            AUTH_REQUEST_CODE,
                            null,
                            0,
                            0,
                            0
                        )
                    } catch (e: Exception) {
                        connected = false
                        status = "Authorization error: ${e.message}"
                    }
                } else {
                    acceptAccessToken(result.accessToken)
                }
            }
            .addOnFailureListener {
                authBusy = false
                connected = false
                status =
                    "Google Drive authorization failed. Reconnect from account settings."
            }
    }

    @Deprecated("Google authorization resolution callback")
    override fun onActivityResult(
        requestCode: Int,
        resultCode: Int,
        data: Intent?
    ) {
        super.onActivityResult(requestCode, resultCode, data)

        if (requestCode != AUTH_REQUEST_CODE) return

        if (resultCode == Activity.RESULT_OK && data != null) {
            try {
                val result =
                    Identity.getAuthorizationClient(this)
                        .getAuthorizationResultFromIntent(data)

                acceptAccessToken(result.accessToken)
            } catch (e: Exception) {
                connected = false
                status = "Google authorization failed: ${e.message}"
            }
        } else {
            connected = false
            status = "Google authorization was cancelled."
        }
    }

    private fun acceptAccessToken(token: String?) {
        if (token.isNullOrBlank()) {
            connected = false
            status = "Google did not return an access token."
            return
        }

        status = "Identifying Google account…"
        io.execute {
            try {
                val connection = URL("https://www.googleapis.com/oauth2/v2/userinfo")
                    .openConnection() as HttpURLConnection
                val email: String
                val displayName: String
                try {
                    connection.requestMethod = "GET"
                    connection.setRequestProperty("Authorization", "Bearer $token")
                    connection.connectTimeout = 12000
                    connection.readTimeout = 12000
                    if (connection.responseCode !in 200..299) {
                        throw IllegalStateException("Could not identify the selected Google account.")
                    }
                    val profile = JSONObject(connection.inputStream.bufferedReader().use { it.readText() })
                    email = profile.optString("email").trim()
                    displayName = profile.optString("name", email).ifBlank { email }
                } finally {
                    connection.disconnect()
                }
                if (email.isBlank()) throw IllegalStateException("Google did not return an account email.")

                val isFirstSavedAccount = DriveTokenVault.accounts(applicationContext).isEmpty()
                DriveTokenVault.save(applicationContext, email, token)
                DriveTokenVault.saveAccount(applicationContext, DriveAccount(email, email, displayName))
                DriveTokenVault.setActiveAccountId(applicationContext, email)

                runOnUiThread {
                    activeAccountId = email
                    activeAccountEmail = email
                    accessToken = token
                    connected = true
                    status = "Connected: $email"
                    historySync = WatchHistorySync(this@MainActivity, email, migrateLegacy = isFirstSavedAccount)
                    io.execute {
                        val savedHistory = try { historySync.loadLocal() } catch (_: Exception) { mutableMapOf() }
                        runOnUiThread {
                            watchRecords.clear()
                            watchRecords.putAll(savedHistory)
                            syncHistory(token)
                        }
                    }
                    if (screen == "drive" || screen == "videos") {
                        folderStack.clear()
                        currentSharedDriveId = null
                        folderId = "root"
                        folderName = "My Drive"
                        loadFolder("root")
                    }
                }
            } catch (e: Exception) {
                runOnUiThread {
                    connected = false
                    status = "Google account setup failed: ${e.message}"
                }
            }
        }
    }

    private fun disconnectDrive() {
        saveCurrentProgress()
        accessToken = null
        try { DriveTokenVault.clear(applicationContext, activeAccountId) } catch (_: Exception) { }
        connected = false
        driveItems.clear()
        folderStack.clear()
        folderId = "root"
        folderName = "My Drive"

        leavePlayer()
        screen = "videos"

        status =
            "Google Drive disconnected. Saved accounts, local downloads and watch history are retained."
    }

    // ---------------------------------------------------------
    // DOWNLOAD MANAGER
    // ---------------------------------------------------------

    private fun enqueueTelegramDownload(lecture: TelegramLecture) {
        val existing = DownloadStore.find(this, lecture.stableId, "telegram")
        if (existing != null && File(existing.localPath).isFile) {
            Toast.makeText(this, "Already available offline.", Toast.LENGTH_SHORT).show()
            return
        }
        if (
            Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
        try {
            downloadRepository.enqueueTelegram(lecture)
            Toast.makeText(this, "Added to offline downloads.", Toast.LENGTH_SHORT).show()
        } catch (error: Exception) {
            Toast.makeText(this, "Could not queue download: ${error.message}", Toast.LENGTH_LONG).show()
        }
    }

    private fun requestDownload(file: DriveItem) {
        if (!connected || accessToken.isNullOrBlank()) {
            Toast.makeText(
                this,
                "Connect Google Drive before downloading.",
                Toast.LENGTH_LONG
            ).show()

            authorizeDrive()
            return
        }

        if (
            Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            pendingDownload = file

            notificationPermissionLauncher.launch(
                Manifest.permission.POST_NOTIFICATIONS
            )
        } else {
            enqueueDownload(file)
        }
    }

    private fun enqueueDownload(file: DriveItem) {
        val existing = DownloadStore.find(this, file.id, file.accountId)

        if (
            existing != null &&
            File(existing.localPath).isFile
        ) {
            Toast.makeText(
                this,
                "Already available offline.",
                Toast.LENGTH_SHORT
            ).show()
            return
        }

        try {
            downloadRepository.enqueue(file)

            Toast.makeText(
                this,
                "Added to download queue: ${file.name}",
                Toast.LENGTH_SHORT
            ).show()
        } catch (e: Exception) {
            Toast.makeText(
                this,
                "Could not start download: ${e.message}",
                Toast.LENGTH_LONG
            ).show()
        }
    }

    private fun accountIdForWork(work: WorkInfo): String {
        val key = work.tags.firstOrNull { it.startsWith("medvault_account_") }
            ?.removePrefix("medvault_account_")
        return DriveTokenVault.accounts(this)
            .firstOrNull { DownloadRepository.accountKey(it.id) == key }
            ?.id ?: activeAccountId
    }

    private fun retryDownload(work: WorkInfo) {
        if ("medvault_source_telegram" in work.tags) {
            val stableId = work.tags.firstOrNull { it.startsWith("medvault_telegram_id_") }
                ?.removePrefix("medvault_telegram_id_")
            if (!stableId.isNullOrBlank() && downloadRepository.resumeTelegram(stableId) != null) {
                Toast.makeText(this, "Download queued again.", Toast.LENGTH_SHORT).show()
            } else {
                Toast.makeText(
                    this,
                    "Retry this download from its lecture listing.",
                    Toast.LENGTH_LONG
                ).show()
            }
            return
        }

        val fileId = work.tags
            .firstOrNull {
                it.startsWith(DOWNLOAD_TAG_PREFIX)
            }
            ?.removePrefix(DOWNLOAD_TAG_PREFIX)

        if (fileId.isNullOrBlank()) {
            Toast.makeText(
                this,
                "Could not identify this download.",
                Toast.LENGTH_LONG
            ).show()
            return
        }

        val name =
            work.progress.getString(
                DriveDownloadWorker.KEY_FILE_NAME
            )
                ?: work.outputData.getString("file_name")
                ?: "lecture_$fileId.mp4"

        val accountId = accountIdForWork(work)
        val file = DriveItem(
            id = fileId,
            name = name,
            mimeType = "video/mp4",
            accountId = accountId
        )

        if (DriveTokenVault.get(this, accountId).isNullOrBlank()) {
            activeAccountId = accountId
            activeAccountEmail = DriveTokenVault.accounts(this).firstOrNull { it.id == accountId }?.email ?: accountId
            DriveTokenVault.setActiveAccountId(this, accountId)
            Toast.makeText(
                this,
                "Reconnect the Google account that owns this download.",
                Toast.LENGTH_LONG
            ).show()

            authorizeDrive()
            return
        }

        try {
            downloadRepository.resume(file)

            Toast.makeText(
                this,
                "Download queued again.",
                Toast.LENGTH_SHORT
            ).show()
        } catch (e: Exception) {
            Toast.makeText(
                this,
                "Retry failed: ${e.message}",
                Toast.LENGTH_LONG
            ).show()
        }
    }

    private fun deleteOfflineDownload(
        lecture: DownloadedLecture
    ) {
        val file = File(lecture.localPath)

        if (file.exists() && !file.delete()) {
            Toast.makeText(
                this,
                "Could not delete downloaded file.",
                Toast.LENGTH_LONG
            ).show()
            return
        }

        DownloadStore.delete(this, lecture.fileId, lecture.accountId)

        Toast.makeText(
            this,
            "Offline lecture deleted.",
            Toast.LENGTH_SHORT
        ).show()
    }

    private fun startOfflineVideo(
        lecture: DownloadedLecture
    ) {
        if (lecture.source == "telegram" || lecture.source == "local") {
            val telegramLecture = TelegramLecture(
                stableId = lecture.fileId,
                chatId = lecture.chatId,
                topicId = lecture.topicId,
                messageId = lecture.messageId,
                title = lecture.name,
                fileName = File(lecture.localPath).name,
                caption = "",
                fileId = lecture.telegramFileId,
                fileSizeBytes = File(lecture.localPath).length(),
                durationSeconds = lecture.durationSeconds,
                mimeType = lecture.mimeType,
                thumbnailFileId = null,
                messageDate = 0
            )
            startTelegramVideo(telegramLecture)
            return
        }
        if (activeAccountId != lecture.accountId) {
            activeAccountId = lecture.accountId
            activeAccountEmail = DriveTokenVault.accounts(this)
                .firstOrNull { it.id == lecture.accountId }?.email ?: lecture.accountId
            DriveTokenVault.setActiveAccountId(this, lecture.accountId)
            historySync = WatchHistorySync(this, lecture.accountId)
            try {
                watchRecords.clear()
                watchRecords.putAll(historySync.loadLocal())
            } catch (_: Exception) {
                watchRecords.clear()
            }
            accessToken = DriveTokenVault.get(this, lecture.accountId)
            connected = !accessToken.isNullOrBlank()
        }
        val file = File(lecture.localPath)

        if (!file.isFile) {
            DownloadStore.delete(this, lecture.fileId)

            Toast.makeText(
                this,
                "Downloaded file is missing.",
                Toast.LENGTH_LONG
            ).show()
            return
        }

        val item = DriveItem(
            id = lecture.fileId,
            name = lecture.name,
            mimeType = "video/mp4",
            accountId = lecture.accountId
        )

        startVideo(
            item = item,
            token = null,
            localPath = file.absolutePath
        )
    }

    // ---------------------------------------------------------
    // WATCH HISTORY
    // ---------------------------------------------------------

    private fun syncHistory(token: String) {
        val snapshot = watchRecords.toMap()
        val syncStore = historySync

        io.execute {
            try {
                val merged = syncStore.sync(token, snapshot)

                runOnUiThread {
                    watchRecords.clear()
                    watchRecords.putAll(merged)
                    status = "Watch history synced."
                }
            } catch (e: Exception) {
                runOnUiThread {
                    status = "History sync failed: ${e.message}"
                }
            }
        }
    }

    private fun saveProgress(
        position: Long,
        duration: Long
    ) {
        val file = selectedVideo ?: return
        if (duration <= 0L) return
        selectedTelegramLecture?.let { lecture ->
            val completed = position >= (duration * 0.95f).toLong()
            val savedPosition = if (completed) duration else position.coerceAtLeast(0L)
            getSharedPreferences("telegram_playback_local", MODE_PRIVATE).edit()
                .putLong(lecture.stableId, savedPosition)
                .apply()
            val record = WatchRecord(
                fileId = lecture.stableId,
                name = lecture.title,
                positionMs = savedPosition,
                durationMs = duration,
                updatedAt = System.currentTimeMillis(),
                completed = completed,
                accountId = "telegram-local"
            )
            telegramWatchRecords[lecture.stableId] = record
            getSharedPreferences("telegram_watch_history", MODE_PRIVATE).edit()
                .putString(lecture.stableId, JSONObject()
                    .put("name", record.name)
                    .put("positionMs", record.positionMs)
                    .put("durationMs", record.durationMs)
                    .put("updatedAt", record.updatedAt)
                    .put("completed", record.completed)
                    .toString())
                .apply()
            telegramProgressRevision++
            return
        }

        val completed =
            position >= (duration * 0.95f).toLong()

        val record = WatchRecord(
            fileId = file.id,
            name = file.name,
            positionMs = if (completed) {
                duration
            } else {
                position.coerceAtLeast(0L)
            },
            durationMs = duration,
            updatedAt = System.currentTimeMillis(),
            completed = completed,
            accountId = file.accountId
        )

        watchRecords[file.id] = record

        val snapshot = watchRecords.toMap()
        val syncStore = historySync

        io.execute {
            try {
                syncStore.saveLocal(snapshot)
            } catch (_: Exception) {
            }
        }
    }

    private fun saveCurrentProgress() {
        val currentPlayer = player ?: return
        val duration = currentPlayer.duration

        if (duration > 0L) {
            saveProgress(
                currentPlayer.currentPosition,
                duration
            )
        }
    }

    // ---------------------------------------------------------
    // DRIVE BROWSER
    // ---------------------------------------------------------

    private fun browseDrive() {
        if (accessToken.isNullOrBlank()) {
            authorizeDrive()
        } else {
            loadFolder(folderId)
        }
    }

    // Natural, human-readable ordering: folders first, then names with
    // numeric runs compared by value (1, 2, 10 rather than 1, 10, 2).
    private fun sortedDriveItems(items: List<DriveItem>): List<DriveItem> {
        fun compareNatural(a: String, b: String): Int {
            var i = 0
            var j = 0
            while (i < a.length && j < b.length) {
                val aDigit = a[i].isDigit()
                val bDigit = b[j].isDigit()
                if (aDigit && bDigit) {
                    var aEnd = i
                    var bEnd = j
                    while (aEnd < a.length && a[aEnd].isDigit()) aEnd++
                    while (bEnd < b.length && b[bEnd].isDigit()) bEnd++
                    val aRaw = a.substring(i, aEnd)
                    val bRaw = b.substring(j, bEnd)
                    val aNumber = aRaw.trimStart('0').ifEmpty { "0" }
                    val bNumber = bRaw.trimStart('0').ifEmpty { "0" }
                    val numberCompare = when {
                        aNumber.length != bNumber.length -> aNumber.length.compareTo(bNumber.length)
                        else -> aNumber.compareTo(bNumber)
                    }
                    if (numberCompare != 0) return numberCompare
                    // Stable tie-break for names such as "01" and "1".
                    val rawCompare = aRaw.length.compareTo(bRaw.length)
                    if (rawCompare != 0) return rawCompare
                    i = aEnd
                    j = bEnd
                } else {
                    val charCompare = a[i].lowercaseChar().compareTo(b[j].lowercaseChar())
                    if (charCompare != 0) return charCompare
                    i++
                    j++
                }
            }
            return (a.length - i).compareTo(b.length - j)
        }

        return items.sortedWith { left, right ->
            val leftIsFolder = left.mimeType == FOLDER_MIME || left.isSharedDriveRoot
            val rightIsFolder = right.mimeType == FOLDER_MIME || right.isSharedDriveRoot
            when {
                leftIsFolder && !rightIsFolder -> -1
                !leftIsFolder && rightIsFolder -> 1
                else -> compareNatural(left.name, right.name)
            }
        }
    }

    private fun loadFolder(targetFolderId: String) {
        driveSearchActive = false
        val token = accessToken

        if (token.isNullOrBlank()) {
            status = "Connect Google Drive from account settings."
            authorizeDrive()
            return
        }

        val serial = ++requestSerial
        val accountId = activeAccountId
        val targetSharedDriveId = currentSharedDriveId

        loading = true
        status = "Loading $folderName…"
        driveItems.clear()

        io.execute {
            try {
                val found = mutableListOf<DriveItem>()
                var pageToken: String? = null

                do {
                    val parentId = if (targetFolderId == "root" && targetSharedDriveId != null) targetSharedDriveId else targetFolderId
                    val query =
                        "'${parentId.replace("'", "\\'")}' in parents and trashed=false"

                    val builder = Uri.parse(
                        "https://www.googleapis.com/drive/v3/files"
                    ).buildUpon()
                        .appendQueryParameter("q", query)
                        .appendQueryParameter(
                            "fields",
                            "nextPageToken,files(id,name,mimeType,driveId,size)"
                        )
                        .appendQueryParameter("pageSize", "100")
                        .appendQueryParameter("orderBy", "folder,name")
                        .appendQueryParameter("supportsAllDrives", "true")
                        .appendQueryParameter("includeItemsFromAllDrives", "true")
                        .appendQueryParameter("corpora", if (targetSharedDriveId != null) "drive" else "user")
                        .also { if (targetSharedDriveId != null) it.appendQueryParameter("driveId", targetSharedDriveId) }

                    pageToken?.let {
                        builder.appendQueryParameter("pageToken", it)
                    }

                    val connection =
                        URL(builder.build().toString())
                            .openConnection() as HttpURLConnection

                    val response: String

                    try {
                        connection.requestMethod = "GET"
                        connection.setRequestProperty(
                            "Authorization",
                            "Bearer $token"
                        )
                        connection.connectTimeout = 15000
                        connection.readTimeout = 20000

                        val code = connection.responseCode

                        if (code !in 200..299) {
                            val detail = connection.errorStream
                                ?.bufferedReader()
                                ?.use { it.readText() }
                                ?: "HTTP $code"

                            if (code == 401) {
                                throw SecurityException(
                                    "Google access expired. Reconnect from account settings."
                                )
                            }

                            throw IllegalStateException(
                                "Drive request failed ($code): $detail"
                            )
                        }

                        response = connection.inputStream
                            .bufferedReader()
                            .use { it.readText() }
                    } finally {
                        connection.disconnect()
                    }

                    val json = JSONObject(response)
                    val files = json.optJSONArray("files")

                    if (files != null) {
                        for (index in 0 until files.length()) {
                            val file = files.getJSONObject(index)

                            found += DriveItem(
                                file.getString("id"),
                                file.getString("name"),
                                file.getString("mimeType"),
                                accountId = accountId,
                                sharedDriveId = file.optString("driveId").takeIf { it.isNotBlank() }
                            )
                        }
                    }

                    pageToken = json.optString("nextPageToken")
                        .takeIf { it.isNotBlank() }

                } while (pageToken != null)

                if (targetFolderId == "root" && targetSharedDriveId == null) {
                    found.addAll(listSharedDrives(token, accountId))
                }

                runOnUiThread {
                    if (
                        serial == requestSerial &&
                        !isFinishing
                    ) {
                        driveItems.clear()
                        driveItems.addAll(sortedDriveItems(found))
                        loading = false
                        status = "${found.size} items"
                    }
                }
            } catch (error: Exception) {
                runOnUiThread {
                    if (
                        serial == requestSerial &&
                        !isFinishing
                    ) {
                        loading = false
                        status =
                            error.message ?: "Could not load Drive."

                        if (error is SecurityException) {
                            connected = false
                            accessToken = null

                            try {
                                DriveTokenVault.clear(applicationContext)
                            } catch (_: Exception) {
                            }
                        }
                    }
                }
            }
        }
    }

    private fun listSharedDrives(token: String, accountId: String): List<DriveItem> {
        val result = mutableListOf<DriveItem>()
        var pageToken: String? = null
        do {
            val builder = Uri.parse("https://www.googleapis.com/drive/v3/drives")
                .buildUpon()
                .appendQueryParameter("pageSize", "100")
                .appendQueryParameter("fields", "nextPageToken,drives(id,name)")
                .appendQueryParameter("useDomainAdminAccess", "false")
            pageToken?.let { builder.appendQueryParameter("pageToken", it) }
            val connection = URL(builder.build().toString()).openConnection() as HttpURLConnection
            val response: String
            try {
                connection.requestMethod = "GET"
                connection.setRequestProperty("Authorization", "Bearer $token")
                connection.connectTimeout = 15000
                connection.readTimeout = 20000
                val code = connection.responseCode
                if (code !in 200..299) {
                    val detail = connection.errorStream?.bufferedReader()?.use { it.readText() } ?: "HTTP $code"
                    throw IllegalStateException("Shared Drive list failed ($code): $detail")
                }
                response = connection.inputStream.bufferedReader().use { it.readText() }
            } finally {
                connection.disconnect()
            }
            val json = JSONObject(response)
            val drives = json.optJSONArray("drives") ?: org.json.JSONArray()
            for (i in 0 until drives.length()) {
                val drive = drives.getJSONObject(i)
                val id = drive.getString("id")
                result += DriveItem(
                    id = id,
                    name = drive.getString("name"),
                    mimeType = FOLDER_MIME,
                    accountId = accountId,
                    sharedDriveId = id,
                    isSharedDriveRoot = true
                )
            }
            pageToken = json.optString("nextPageToken").takeIf { it.isNotBlank() }
        } while (pageToken != null)
        return result
    }

    private fun searchDrive(rawQuery: String) {
        val queryText = rawQuery.trim()
        if (queryText.isBlank()) {
            driveSearchActive = false
            loadFolder(folderId)
            return
        }

        val token = accessToken
        if (token.isNullOrBlank()) {
            status = "Connect Google Drive before searching."
            authorizeDrive()
            return
        }

        val serial = ++requestSerial
        val accountId = activeAccountId
        if (!driveSearchActive) {
            folderIdBeforeSearch = folderId
            folderNameBeforeSearch = folderName
        }
        driveSearchActive = true
        loading = true
        folderName = "Drive search"
        status = "Searching all of Google Drive…"
        driveItems.clear()

        io.execute {
            try {
                val found = mutableListOf<DriveItem>()
                var pageToken: String? = null
                val escaped = queryText.replace("\\", "\\\\").replace("'", "\\'")
                val driveQuery = "name contains '$escaped' and trashed=false"

                do {
                    val builder = Uri.parse(
                        "https://www.googleapis.com/drive/v3/files"
                    ).buildUpon()
                        .appendQueryParameter("q", driveQuery)
                        .appendQueryParameter("fields", "nextPageToken,files(id,name,mimeType,driveId,size)")
                        .appendQueryParameter("pageSize", "100")
                        .appendQueryParameter("orderBy", "folder,name")
                        .appendQueryParameter("supportsAllDrives", "true")
                        .appendQueryParameter("includeItemsFromAllDrives", "true")
                        .appendQueryParameter("corpora", "user")

                    pageToken?.let { builder.appendQueryParameter("pageToken", it) }
                    val connection = URL(builder.build().toString())
                        .openConnection() as HttpURLConnection

                    val response: String
                    try {
                        connection.requestMethod = "GET"
                        connection.setRequestProperty("Authorization", "Bearer $token")
                        connection.connectTimeout = 15000
                        connection.readTimeout = 20000
                        val code = connection.responseCode
                        if (code !in 200..299) {
                            val detail = connection.errorStream?.bufferedReader()?.use { it.readText() }
                                ?: "HTTP $code"
                            if (code == 401) {
                                throw SecurityException("Google access expired. Reconnect from account settings.")
                            }
                            throw IllegalStateException("Drive search failed ($code): $detail")
                        }
                        response = connection.inputStream.bufferedReader().use { it.readText() }
                    } finally {
                        connection.disconnect()
                    }

                    val json = JSONObject(response)
                    val files = json.optJSONArray("files") ?: org.json.JSONArray()
                    for (index in 0 until files.length()) {
                        val file = files.getJSONObject(index)
                        found += DriveItem(
                            file.getString("id"),
                            file.getString("name"),
                            file.getString("mimeType"),
                            accountId = accountId,
                            sharedDriveId = file.optString("driveId").takeIf { it.isNotBlank() }
                        )
                    }
                    pageToken = json.optString("nextPageToken").takeIf { it.isNotBlank() }
                } while (pageToken != null)

                runOnUiThread {
                    if (serial == requestSerial && !isFinishing) {
                        driveItems.clear()
                        driveItems.addAll(sortedDriveItems(found))
                        loading = false
                        status = "${found.size} results across Google Drive"
                    }
                }
            } catch (error: Exception) {
                runOnUiThread {
                    if (serial == requestSerial && !isFinishing) {
                        loading = false
                        status = error.message ?: "Could not search Google Drive."
                        if (error is SecurityException) {
                            connected = false
                            accessToken = null
                            try { DriveTokenVault.clear(applicationContext) } catch (_: Exception) { }
                        }
                    }
                }
            }
        }
    }

    private fun openFolder(item: DriveItem) {
        if (loading || item.mimeType != FOLDER_MIME) return
        if (driveSearchActive) {
            folderStack.add(FolderLocation(folderIdBeforeSearch, folderNameBeforeSearch, currentSharedDriveId))
            driveSearchActive = false
        } else {
            folderStack.add(FolderLocation(folderId, folderName, currentSharedDriveId))
        }

        if (item.isSharedDriveRoot) {
            currentSharedDriveId = item.sharedDriveId
            folderId = "root"
        } else {
            currentSharedDriveId = item.sharedDriveId
            folderId = item.id
        }
        folderName = item.name
        loadFolder(folderId)
    }

    private fun goBackFolder() {
        if (folderStack.isEmpty()) {
            screen = "home"
            return
        }

        val previous =
            folderStack.removeAt(folderStack.lastIndex)

        folderId = previous.id
        folderName = previous.name
        currentSharedDriveId = previous.sharedDriveId

        loadFolder(previous.id)
    }

    private fun openFile(item: DriveItem) {
        val supported =
            item.mimeType.startsWith("video/") ||
                listOf(".mp4", ".mkv", ".webm", ".mov")
                    .any { item.name.endsWith(it, true) }

        if (!supported) {
            Toast.makeText(
                this,
                "This file type is not supported yet.",
                Toast.LENGTH_SHORT
            ).show()
            return
        }

        val token = accessToken

        if (token.isNullOrBlank()) {
            authorizeDrive()

            Toast.makeText(
                this,
                "Reconnect Google Drive, then try again.",
                Toast.LENGTH_LONG
            ).show()

            return
        }

        startVideo(item, token)
    }

    // ---------------------------------------------------------
    // VIDEO PLAYER: ONLINE AND OFFLINE
    // ---------------------------------------------------------

    private fun startVideo(
        item: DriveItem,
        token: String?,
        localPath: String? = null
    ) {
        saveCurrentProgress()
        selectedTelegramLecture = null
        player?.release()

        val resumePosition =
            watchRecords[item.id]
                ?.takeIf { !it.completed }
                ?.positionMs ?: 0L

        val newPlayer = if (localPath != null) {
            // Default player data source supports local file URIs.
            buildHardenedExoPlayer(null)
        } else {
            val validToken = token
                ?: throw IllegalStateException(
                    "Google Drive token is unavailable."
                )

            val httpFactory =
                DefaultHttpDataSource.Factory()
                    .setDefaultRequestProperties(
                        mapOf(
                            "Authorization" to "Bearer $validToken"
                        )
                    )
                    .setConnectTimeoutMs(20000)
                    .setReadTimeoutMs(30000)
                    .setAllowCrossProtocolRedirects(false)

            val dataSourceFactory =
                DefaultDataSource.Factory(
                    this,
                    httpFactory
                )

            buildHardenedExoPlayer(DefaultMediaSourceFactory(dataSourceFactory))
        }

        player = newPlayer
        selectedVideo = item
        if (screen != "player") playerReturnScreen = screen
        screen = "player"

        var resumeApplied = false

        newPlayer.addListener(
            object : Player.Listener {

                override fun onPlaybackStateChanged(state: Int) {
                    if (
                        state == Player.STATE_READY &&
                        !resumeApplied &&
                        resumePosition > 0L
                    ) {
                        newPlayer.seekTo(resumePosition)
                        resumeApplied = true
                    }
                }

                override fun onPlayerError(
                    error: androidx.media3.common.PlaybackException
                ) {
                    var cause: Throwable? = error
                    var authorizationExpired = false
                    while (cause != null) {
                        if (
                            cause is HttpDataSource.InvalidResponseCodeException &&
                            cause.responseCode == 401
                        ) {
                            authorizationExpired = true
                            break
                        }
                        cause = cause.cause
                    }

                    runOnUiThread {
                        if (authorizationExpired) {
                            accessToken = null
                            connected = false
                            status = "Google access expired. Reconnect Google Drive to continue streaming."
                            try {
                                DriveTokenVault.clear(applicationContext)
                            } catch (_: Exception) {
                            }
                        } else {
                            status = "Playback error: ${error.message}"
                        }

                        Toast.makeText(
                            this@MainActivity,
                            if (authorizationExpired) {
                                "Google access expired. Reconnect Drive."
                            } else {
                                "Playback failed: ${error.errorCodeName}"
                            },
                            Toast.LENGTH_LONG
                        ).show()
                    }
                }
            }
        )

        val mediaUri = if (localPath != null) {
            Uri.fromFile(File(localPath))
        } else {
            Uri.parse(
                "https://www.googleapis.com/drive/v3/files/" +
                    "${Uri.encode(item.id)}?alt=media&supportsAllDrives=true"
            )
        }

        newPlayer.setMediaItem(
            MediaItem.fromUri(mediaUri)
        )

        newPlayer.prepare()
        newPlayer.playWhenReady = true
    }

    private fun markTelegramLectureComplete(lecture: TelegramLecture, completed: Boolean) {
        val currentDuration = player?.duration?.takeIf { it > 0L }
            ?: (lecture.durationSeconds.toLong() * 1000L)
        val existing = telegramWatchRecords[lecture.stableId]
        val finalDuration = currentDuration.coerceAtLeast(existing?.durationMs ?: 0L).coerceAtLeast(1L)
        val position = if (completed) finalDuration else (existing?.positionMs ?: 0L).coerceAtMost((finalDuration * 0.5f).toLong())
        getSharedPreferences("telegram_playback_local", MODE_PRIVATE).edit()
            .putLong(lecture.stableId, position)
            .apply()
        val record = WatchRecord(
            fileId = lecture.stableId,
            name = lecture.title,
            positionMs = position,
            durationMs = finalDuration,
            updatedAt = System.currentTimeMillis(),
            completed = completed,
            accountId = "telegram-local"
        )
        telegramWatchRecords[lecture.stableId] = record
        getSharedPreferences("telegram_watch_history", MODE_PRIVATE).edit()
            .putString(
                lecture.stableId,
                JSONObject()
                    .put("name", record.name)
                    .put("positionMs", record.positionMs)
                    .put("durationMs", record.durationMs)
                    .put("updatedAt", record.updatedAt)
                    .put("completed", record.completed)
                    .toString()
            )
            .apply()
        telegramProgressRevision++
    }

    private fun buildHardenedExoPlayer(mediaSourceFactory: MediaSource.Factory?): ExoPlayer {
        val audioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
            .build()
        return ExoPlayer.Builder(this)
            .apply {
                if (mediaSourceFactory != null) setMediaSourceFactory(mediaSourceFactory)
            }
            .setAudioAttributes(audioAttributes, true)
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .build()
            .apply {
                videoScalingMode = C.VIDEO_SCALING_MODE_SCALE_TO_FIT
            }
    }

    private fun reopenTelegramHistoryRecord(record: WatchRecord) {
        val parts = record.fileId.split(":", limit = 3)
        val chatId = parts.getOrNull(0)?.toLongOrNull()
        val topicId = parts.getOrNull(1)?.toIntOrNull()
        val messageId = parts.getOrNull(2)?.toLongOrNull()
        if (chatId == null || topicId == null || messageId == null) {
            Toast.makeText(this, "This lecture's saved reference is invalid.", Toast.LENGTH_LONG).show()
            return
        }
        val manager = TelegramAuthManager.getInstance(this)
        val requestStarted = java.util.concurrent.atomic.AtomicBoolean(false)
        lifecycleScope.launch {
            manager.state.collect { state ->
                when (state) {
                    is TelegramAuthManager.State.Ready -> {
                        if (requestStarted.compareAndSet(false, true)) {
                            manager.sendRequest(TdApi.GetMessage(chatId, messageId)) { result ->
                                when (result) {
                                    is TdApi.Message -> {
                                        val lecture = TelegramLecture.fromMessage(chatId, topicId, result)
                                        runOnUiThread {
                                            if (lecture != null) startTelegramVideo(lecture)
                                            else Toast.makeText(this@MainActivity, "The saved message is no longer a playable lecture.", Toast.LENGTH_LONG).show()
                                        }
                                    }
                                    is TdApi.Error -> {
                                        TelegramTdLibGuard.recordErrorIfFloodWait(result)
                                        runOnUiThread {
                                            Toast.makeText(this@MainActivity, "Could not reopen lecture: ${result.message}", Toast.LENGTH_LONG).show()
                                        }
                                    }
                                    else -> runOnUiThread {
                                        Toast.makeText(this@MainActivity, "Could not reopen this lecture.", Toast.LENGTH_LONG).show()
                                    }
                                }
                            }
                        }
                    }
                    is TelegramAuthManager.State.Failed -> {
                        Toast.makeText(this@MainActivity, "Library service is unavailable: ${state.message}", Toast.LENGTH_LONG).show()
                    }
                    else -> Unit
                }
            }
        }
        manager.start()
    }

    private fun startTelegramVideo(lecture: TelegramLecture) {
        saveCurrentProgress()
        val auth = TelegramAuthManager.getInstance(this)
        selectedTelegramLecture?.fileId?.let { prevId ->
            if (prevId != lecture.fileId) TelegramTdLibGuard.releaseStream(auth, prevId)
        }
        player?.release()

        val seekOverride = pendingSeekOverrideMs
        pendingSeekOverrideMs = null
        val resumePosition = seekOverride ?: getSharedPreferences("telegram_playback_local", MODE_PRIVATE)
            .getLong(lecture.stableId, 0L)
        val savedSpeed = getSharedPreferences("medvault_app_settings", MODE_PRIVATE)
            .getFloat("playback_speed", 1f)
            .coerceIn(0.5f, 3f)
        val offlineCopy = (DownloadStore.find(this, lecture.stableId, "telegram")
            ?: DownloadStore.find(this, lecture.stableId, "local"))
            ?.localPath?.let(::File)?.takeIf { it.isFile }
        val sourceFactory = TelegramRangeDataSource.Factory(auth, lecture.fileId, lecture.fileSizeBytes)
        val newPlayer = if (offlineCopy != null) {
            buildHardenedExoPlayer(null)
        } else {
            buildHardenedExoPlayer(DefaultMediaSourceFactory(sourceFactory))
        }
        newPlayer.setPlaybackSpeed(savedSpeed)

        player = newPlayer
        selectedTelegramLecture = lecture
        selectedVideo = DriveItem(
            id = lecture.stableId,
            name = lecture.title,
            mimeType = lecture.mimeType,
            accountId = if (lecture.stableId.startsWith("local:")) "local" else "telegram-local"
        )
        if (screen != "player") playerReturnScreen = screen
        screen = "player"
        miniPlayerVisible = false

        var resumeApplied = false
        newPlayer.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_READY && !resumeApplied && resumePosition > 0L) {
                    val dur = newPlayer.duration
                    val target = if (dur > 0L && seekOverride == null && resumePosition >= (dur * 0.96f).toLong()) 0L else resumePosition
                    if (target > 0L) newPlayer.seekTo(target)
                    resumeApplied = true
                } else if (state == Player.STATE_ENDED) {
                    saveCurrentProgress()
                }
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (!isPlaying) saveCurrentProgress()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && isInPictureInPictureMode) {
                    runCatching { setPictureInPictureParams(buildPipParams(isPlaying)) }
                }
            }

            override fun onPlaybackParametersChanged(playbackParameters: androidx.media3.common.PlaybackParameters) {
                getSharedPreferences("medvault_app_settings", MODE_PRIVATE).edit()
                    .putFloat("playback_speed", playbackParameters.speed)
                    .apply()
            }

            override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
                runOnUiThread {
                    status = "Video playback error: ${error.message ?: error.errorCodeName}"
                    Toast.makeText(this@MainActivity, "Video playback failed: ${error.errorCodeName}", Toast.LENGTH_LONG).show()
                }
            }
        })

        val mediaItem = MediaItem.Builder()
            .setMediaId(lecture.stableId)
            .setUri(offlineCopy?.let { Uri.fromFile(it) } ?: Uri.parse("telegram://file/${lecture.fileId}"))
            .setMimeType(lecture.mimeType.takeIf { it.startsWith("video/") })
            .build()
        newPlayer.setMediaItem(mediaItem)
        newPlayer.prepare()
        newPlayer.playWhenReady = true
    }

    private fun leavePlayer() {
        saveCurrentProgress()
        val prevFileId = selectedTelegramLecture?.fileId
        if (prevFileId != null && prevFileId > 0) {
            val auth = TelegramAuthManager.getInstance(this)
            TelegramTdLibGuard.releaseStream(auth, prevFileId)
        }

        selectedVideo = null
        selectedTelegramLecture = null

        player?.release()
        player = null

        if (fullscreen) {
            fullscreen = false
            requestedOrientation =
                ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }

        accessToken?.let {
            syncHistory(it)
        }
    }

    private val ACTION_PIP_REWIND = "com.medvault.app.PIP_REWIND"
    private val ACTION_PIP_PLAY_PAUSE = "com.medvault.app.PIP_PLAY_PAUSE"
    private val ACTION_PIP_FORWARD = "com.medvault.app.PIP_FORWARD"

    private val pipActionReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val activePlayer = player ?: return
            when (intent?.action) {
                ACTION_PIP_REWIND -> {
                    activePlayer.seekTo((activePlayer.currentPosition - 10_000L).coerceAtLeast(0L))
                }
                ACTION_PIP_PLAY_PAUSE -> {
                    if (activePlayer.isPlaying) activePlayer.pause() else activePlayer.play()
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && isInPictureInPictureMode) {
                        runCatching { setPictureInPictureParams(buildPipParams(activePlayer.isPlaying)) }
                    }
                }
                ACTION_PIP_FORWARD -> {
                    val dur = activePlayer.duration
                    val next = activePlayer.currentPosition + 10_000L
                    activePlayer.seekTo(if (dur > 0L) next.coerceAtMost(dur) else next)
                }
            }
        }
    }

    private fun toggleFullscreen() {
        fullscreen = !fullscreen
        val isTablet = resources.configuration.smallestScreenWidthDp >= 600
        requestedOrientation = when {
            isTablet -> ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            fullscreen -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            else -> ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
    }

    private fun buildPipParams(isPlayingNow: Boolean): PictureInPictureParams {
        val builder = PictureInPictureParams.Builder().setAspectRatio(Rational(16, 9))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            fun pipPending(action: String, reqCode: Int): PendingIntent =
                PendingIntent.getBroadcast(
                    this,
                    reqCode,
                    Intent(action).setPackage(packageName),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
            val actions = listOf(
                RemoteAction(
                    AndroidIcon.createWithResource(this, android.R.drawable.ic_media_rew),
                    "Rewind 10s",
                    "Rewind 10 seconds",
                    pipPending(ACTION_PIP_REWIND, 101)
                ),
                RemoteAction(
                    AndroidIcon.createWithResource(
                        this,
                        if (isPlayingNow) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play
                    ),
                    if (isPlayingNow) "Pause" else "Play",
                    if (isPlayingNow) "Pause lecture" else "Play lecture",
                    pipPending(ACTION_PIP_PLAY_PAUSE, 102)
                ),
                RemoteAction(
                    AndroidIcon.createWithResource(this, android.R.drawable.ic_media_ff),
                    "Forward 10s",
                    "Forward 10 seconds",
                    pipPending(ACTION_PIP_FORWARD, 103)
                )
            )
            builder.setActions(actions)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(isPlayingNow)
        }
        return builder.build()
    }

    private fun enterPip() {
        if (
            Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            selectedVideo == null
        ) return

        try {
            enterPictureInPictureMode(buildPipParams(player?.isPlaying == true))
        } catch (_: Exception) {
            Toast.makeText(
                this,
                "Picture-in-Picture is unavailable.",
                Toast.LENGTH_SHORT
            ).show()
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()

        if (
            selectedVideo != null &&
            player?.isPlaying == true
        ) {
            enterPip()
        }
    }

    override fun onPause() {
        saveCurrentProgress()
        super.onPause()
    }

    override fun onStop() {
        saveCurrentProgress()
        accessToken?.let { syncHistory(it) }
        super.onStop()
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(
            isInPictureInPictureMode,
            newConfig
        )

        pipMode = isInPictureInPictureMode
        if (!isInPictureInPictureMode) {
            applyImmersiveMode()
        }
    }

    override fun onDestroy() {
        runCatching { unregisterReceiver(pipActionReceiver) }
        saveCurrentProgress()

        requestSerial++

        player?.release()
        player = null

        io.shutdown()

        super.onDestroy()
    }
}

// =============================================================
// ROOT NAVIGATION
// =============================================================

@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
private fun MedVaultRoot(
    showBrandSplash: Boolean,
    launchFlowActive: Boolean,
    connected: Boolean, authBusy: Boolean, loading: Boolean, status: String, telegramProgressRevision: Int,
    items: List<DriveItem>, folderName: String, canGoBack: Boolean,
    selectedVideo: DriveItem?, selectedTelegramLecture: TelegramLecture?, screen: String, activeEdition: MedVaultEdition, onEditionChange: (MedVaultEdition) -> Unit, activeAccountEmail: String,
    onOpenTelegram: () -> Unit, onOpenTelegramLibrary: () -> Unit,
    onPlayTelegramLecture: (TelegramLecture) -> Unit, onDownloadTelegramLecture: (TelegramLecture) -> Unit, onPlayerBack: () -> Unit,
    onSettings: () -> Unit, onGoogleSettings: () -> Unit,
    onTelegramSettings: () -> Unit, onManageTelegramGroups: () -> Unit,
    onOpenQBank: () -> Unit, onOpenOffline: () -> Unit,
    onOpenStudySources: () -> Unit, onLibraryLockBack: () -> Unit, onUnlockLibrarySources: () -> Unit,
    onOpenDailyDose: () -> Unit, onOpenUpdates: () -> Unit, onOpenPractice: () -> Unit,
    onOpenRapidRevision: () -> Unit, onOpenNotes: () -> Unit, onOpenBookmarks: () -> Unit, onOpenPlanner: () -> Unit,
    selectedPdfFile: File?, selectedPdfTitle: String,
    onOpenPdf: (File, String) -> Unit, onClosePdf: () -> Unit,
    accountMenu: Boolean, pipMode: Boolean, fullscreen: Boolean, player: ExoPlayer?,
    miniPlayerVisible: Boolean, onMinimizePlayer: () -> Unit, onExpandMiniPlayer: () -> Unit, onCloseMiniPlayer: () -> Unit,
    history: List<WatchRecord>, downloadWorkItems: List<WorkInfo>,
    activeDownloads: List<ActiveDownload>,
    downloadedLectures: List<DownloadedLecture>, pausedDownloadIds: Set<String>,
    onAccountMenu: (Boolean) -> Unit, onConnect: () -> Unit, onDisconnect: () -> Unit,
    onBrowse: () -> Unit, onRawDrive: () -> Unit, onHome: () -> Unit,
    onFolderBack: () -> Unit, onRefresh: () -> Unit, onGlobalSearch: (String) -> Unit,
    onFolder: (DriveItem) -> Unit, onFile: (DriveItem) -> Unit, onDownload: (DriveItem) -> Unit,
    onHistory: () -> Unit, onContinue: () -> Unit, onDownloads: () -> Unit,
    onHistoryFile: (WatchRecord) -> Unit, onFullscreen: () -> Unit, onPip: () -> Unit,
    onProgress: (Long, Long) -> Unit, onPauseDownload: (WorkInfo) -> Unit,
    onResumeDownload: (WorkInfo) -> Unit, onCancelDownload: (WorkInfo) -> Unit,
    onCancelActiveDownload: (ActiveDownload) -> Unit,
    onPauseResumeActiveDownload: (ActiveDownload) -> Unit,
    onRetryDownload: (WorkInfo) -> Unit, onPlayOffline: (DownloadedLecture) -> Unit,
    onDeleteOffline: (DownloadedLecture) -> Unit,
    onOpenSpotlight: () -> Unit = {},
    selectedPdfInitialPage: Int? = null,
    onOpenPdfAtPage: (File, String, Int?) -> Unit = { file, title, _ -> onOpenPdf(file, title) },
    onOpenPdfExternal: (File, String) -> Unit = { _, _ -> },
    onMarkTelegramComplete: (TelegramLecture, Boolean) -> Unit = { _, _ -> },
    onOpenLectureAt: (WatchRecord, Long?) -> Unit = { rec, _ -> onHistoryFile(rec) },
    onLocalImportChanged: () -> Unit = {},
    onOpenSlideNotes: () -> Unit = {}
) {
    val telegramLibraryState = remember { TelegramLibraryScreenState() }
    val reducedMotion = rememberReducedMotion()
    var dockCompact by remember { mutableStateOf(false) }
    var dockScrollAccumulator by remember { mutableFloatStateOf(0f) }
    val dockScrollThreshold = with(LocalDensity.current) { 28.dp.toPx() }
    val dockScrollConnection = remember(dockScrollThreshold) {
        object : NestedScrollConnection {
            override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
                val dy = consumed.y
                if (dy == 0f) return Offset.Zero
                dockScrollAccumulator += dy
                if (dockScrollAccumulator <= -dockScrollThreshold) {
                    dockCompact = true
                    dockScrollAccumulator = 0f
                } else if (dockScrollAccumulator >= dockScrollThreshold) {
                    dockCompact = false
                    dockScrollAccumulator = 0f
                }
                return Offset.Zero
            }
        }
    }
    LaunchedEffect(screen) {
        dockCompact = false
        dockScrollAccumulator = 0f
    }
    val qbankLibraryState = remember { TelegramDocumentLibraryState() }
    val notesLibraryState = remember { TelegramDocumentLibraryState() }
    val rapidRevisionState = remember { TelegramLibraryScreenState() }
    val mainTabs = setOf("home", "videos", "qbank", "offline", "settings")
    BackHandler(enabled = screen != "home" && !pipMode) {
        when (screen) {
            "player" -> onPlayerBack()
            "pdf_viewer" -> onClosePdf()
            "settings", "telegram_settings", "telegram", "spotlight" -> onHome()
            "study_sources" -> onLibraryLockBack()
            "library_lock" -> onLibraryLockBack()
            "drive" -> onFolderBack()
            else -> onHome()
        }
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val tabletLayout = maxWidth >= 600.dp
        Row(Modifier.fillMaxSize()) {
            if (tabletLayout && screen in mainTabs && !pipMode && !showBrandSplash && !launchFlowActive) {
                TabletNavigationRail(
                    selected = if (screen == "settings") "home" else screen,
                    onHome = onHome,
                    onVideos = onOpenTelegramLibrary,
                    onQBank = onOpenQBank,
                    onOffline = onOpenOffline
                )
            }
            Box(Modifier.weight(1f).fillMaxHeight()) {
                Box(Modifier.fillMaxSize()) {
    Column(Modifier.fillMaxSize()) {
        AnimatedContent(
            targetState = screen,
            modifier = Modifier.weight(1f).fillMaxWidth().padding(bottom = if (miniPlayerVisible && screen != "player") 68.dp else 0.dp).nestedScroll(dockScrollConnection),
            transitionSpec = {
                if (reducedMotion || initialState == "player" || targetState == "player" || initialState == "pdf_viewer" || targetState == "pdf_viewer") {
                    EnterTransition.None togetherWith ExitTransition.None
                } else if (initialState in mainTabs && targetState in mainTabs) {
                    (fadeIn(animationSpec = tween(220, easing = MedVaultMotion.EmphasizedDecelerate)) +
                        scaleIn(initialScale = 0.985f, animationSpec = MedVaultMotion.SnappySpring)) togetherWith
                        fadeOut(animationSpec = tween(120, easing = MedVaultMotion.EmphasizedAccelerate))
                } else {
                    val isBack = targetState == "home" || (targetState == "videos" && initialState != "home")
                    val enterX: (Int) -> Int = { full -> if (isBack) -full / 4 else full }
                    val exitX: (Int) -> Int = { full -> if (isBack) full else -full / 4 }
                    (slideInHorizontally(initialOffsetX = enterX, animationSpec = LiquidMotion.NavigationOffset) +
                        fadeIn(animationSpec = tween(200, easing = MedVaultMotion.EmphasizedDecelerate))) togetherWith
                        (slideOutHorizontally(targetOffsetX = exitX, animationSpec = LiquidMotion.NavigationOffset) +
                            fadeOut(animationSpec = tween(160, easing = MedVaultMotion.EmphasizedAccelerate)))
                }
            },
            label = "medvault_navigation"
        ) { targetScreen ->
            Surface(Modifier.fillMaxSize(), color = Color.Transparent) {
                when (targetScreen) {
                    "home" -> MedVaultHomeScreen(onVideos = onOpenTelegramLibrary, onQBank = onOpenQBank,
                        onRapidRevision = onOpenRapidRevision, onNotes = onOpenNotes, onBookmarks = onOpenBookmarks, onPlanner = onOpenPlanner, onSettings = onSettings,
                        onHistory = onHistory, history = history.filter { it.accountId == "telegram-local" }, onResumeLecture = onHistoryFile,
                        activeEdition = activeEdition, onEditionChange = onEditionChange, onSpotlight = onOpenSpotlight)
                    "spotlight" -> MedVaultSpotlightScreen(
                        history = history,
                        onBack = onHome,
                        onOpenLectureAt = onOpenLectureAt,
                        onOpenCachedLecture = onPlayTelegramLecture,
                        onOpenPdfAt = onOpenPdfAtPage,
                        onOpenPlanner = onOpenPlanner,
                        onOpenPractice = onOpenPractice
                    )
                    "pdf_viewer" -> {
                        val pdfFile = selectedPdfFile
                        if (pdfFile != null && pdfFile.isFile) {
                            MedVaultPdfViewerScreen(
                                file = pdfFile,
                                title = selectedPdfTitle,
                                initialPage = selectedPdfInitialPage,
                                activeEdition = activeEdition,
                                onBack = onClosePdf,
                                onOpenExternal = onOpenPdfExternal
                            )
                        } else {
                            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                                Text("PDF file not found.", color = Color.White)
                            }
                        }
                    }
                    "videos", "telegram_library" -> TelegramLibraryScreen(onBack = onHome, onConnect = onOpenTelegram,
                        onPlayLecture = onPlayTelegramLecture, onDownloadLecture = onDownloadTelegramLecture,
                        downloadedLectures = downloadedLectures, downloadWorkItems = downloadWorkItems,
                        setupMode = false,
                        onManageSources = {
                            telegramLibraryState.topicsLoadedFor = null
                            telegramLibraryState.topic.value = null
                            telegramLibraryState.messages.value = emptyList()
                            telegramLibraryState.topics.value = emptyList()
                            onOpenStudySources()
                        },
                        onProfile = {
                            telegramLibraryState.topicsLoadedFor = null
                            telegramLibraryState.topic.value = null
                            telegramLibraryState.messages.value = emptyList()
                            telegramLibraryState.topics.value = emptyList()
                            onSettings()
                        },
                        activeEdition = activeEdition, onEditionChange = onEditionChange,
                        state = telegramLibraryState, progressRevision = telegramProgressRevision,
                        onDeleteOffline = onDeleteOffline,
                        watchRecords = history)
                    "telegram_setup" -> TelegramStudySourcesSettingsScreen(onBack = onHome, onConnectAccount = onOpenTelegram)
                    "qbank" -> TelegramDocumentLibraryScreen(MedVaultEdition.QBANK, onHome, onOpenPdf, onOpenStudySources, onOpenTelegram, activeEdition = activeEdition, onOpenPractice = onOpenPractice, state = qbankLibraryState)
                    "notes" -> TelegramDocumentLibraryScreen(MedVaultEdition.NOTES, onHome, onOpenPdf, onOpenStudySources, onOpenTelegram, activeEdition = MedVaultEdition.NOTES, state = notesLibraryState, onOpenSlideNotes = onOpenSlideNotes)
                    "lecture_notes" -> LectureImageNotesGalleryScreen(onBack = onHome)
                    "rapid_revision" -> TelegramLibraryScreen(onBack = onHome, onConnect = onOpenTelegram,
                        onPlayLecture = onPlayTelegramLecture, onDownloadLecture = onDownloadTelegramLecture,
                        downloadedLectures = downloadedLectures, downloadWorkItems = downloadWorkItems,
                        setupMode = false, onManageSources = onOpenStudySources,
                        activeEdition = MedVaultEdition.REVISION, state = rapidRevisionState, progressRevision = telegramProgressRevision,
                        onDeleteOffline = onDeleteOffline,
                        watchRecords = history)
                    "bookmarks" -> MedVaultBookmarksScreen(
                        onBack = onHome,
                        onPlayLecture = onPlayTelegramLecture,
                        onOpenPdf = onOpenPdf,
                        onOpenPdfAtPage = onOpenPdfAtPage,
                        onOpenLectureAt = { rec, seekMs -> onOpenLectureAt(rec, seekMs) }
                    )
                    "planner" -> MedVaultStudyPlannerScreen(onBack = onHome)
                    "offline" -> MedVaultOfflineScreen(downloadedLectures, activeDownloads,
                        onCancelActiveDownload = onCancelActiveDownload, onPauseResumeActiveDownload = onPauseResumeActiveDownload, onOpenPdf = onOpenPdf, onPlayOffline = onPlayOffline,
                        onBack = onHome, onDeleteOffline = onDeleteOffline,
                        watchRecords = history,
                        onRetryActiveDownload = { dl ->
                            dl.workInfo?.let(onRetryDownload) ?: onPauseResumeActiveDownload(dl)
                        },
                        onLocalImportChanged = onLocalImportChanged)
                    "study_sources" -> TelegramStudySourcesSettingsScreen(onBack = onLibraryLockBack, onConnectAccount = onOpenTelegram)
                    "library_lock" -> MedVaultLibraryAccessLockScreen(onBack = onLibraryLockBack, onUnlock = onUnlockLibrarySources)
                    "settings" -> MedVaultSettingsScreen(onBack = onHome, onStudySources = onOpenStudySources, onConnectAccount = onOpenTelegram)
                    "daily_dose" -> MedVaultQuestionScreen(onBack = onHome, dailyMode = true)
                    "practice" -> MedVaultQuestionScreen(onBack = onHome, dailyMode = false)
                    "updates" -> MedicalUpdatesScreen(onBack = onHome)
                    "player" -> {
                        if (selectedVideo != null && player != null) VideoScreen(selectedVideo, player, fullscreen, pipMode,
                            onPlayerBack, onMinimizePlayer, onFullscreen, onPip, onProgress, selectedTelegramLecture, onPlayTelegramLecture, history,
                            activeEdition = activeEdition, onDownloadLecture = onDownloadTelegramLecture,
                            activeDownloads = activeDownloads, downloadedLectures = downloadedLectures,
                            onMarkComplete = onMarkTelegramComplete, onOpenPdf = onOpenPdf)
                        else Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { Text("No video selected.", color = Color.White) }
                    }
                    "telegram_settings" -> TelegramSettingsScreen(onBack = onSettings, onConnect = onOpenTelegram, onManageGroups = onManageTelegramGroups)
                    "telegram" -> TelegramLoginScreen(onBack = onSettings)
                    "history", "continue" -> HistoryScreen(
                        title = if (targetScreen == "history") "Watch history" else "Continue watching",
                        records = if (targetScreen == "continue") history.filter { !it.completed && it.positionMs > 0L } else history,
                        onBack = onHome, onOpen = onHistoryFile)
                    "downloads" -> DownloadManagerScreen(workItems = downloadWorkItems, downloadedLectures = downloadedLectures,
                        pausedIds = pausedDownloadIds, onBack = onHome, onPause = onPauseDownload, onResume = onResumeDownload,
                        onCancel = onCancelDownload, onRetry = onRetryDownload, onPlayOffline = onPlayOffline, onDeleteOffline = onDeleteOffline)
                    "drive" -> DriveBrowser(items = items, folderName = folderName, canGoBack = canGoBack, loading = loading,
                        status = status, onBack = onFolderBack, onRefresh = onRefresh, onGlobalSearch = onGlobalSearch,
                        onFolder = onFolder, onFile = onFile, onDownload = onDownload, onHome = onHome)
                    else -> MedVaultHomeScreen(onVideos = onOpenTelegramLibrary, onQBank = onOpenQBank,
                        onRapidRevision = onOpenRapidRevision, onNotes = onOpenNotes, onBookmarks = onOpenBookmarks, onPlanner = onOpenPlanner, onSettings = onSettings,
                        onHistory = onHistory, history = history.filter { it.accountId == "telegram-local" }, onResumeLecture = onHistoryFile,
                        activeEdition = activeEdition, onEditionChange = onEditionChange, onSpotlight = onOpenSpotlight)
                }
            }
        }
        // The floating dock must leave the entire IME area to the keyboard.
        // WindowInsets.isImeVisible is shared here so every searchable screen gets
        // the same behaviour without per-field keyboard workarounds.
        if (screen in mainTabs && !tabletLayout && !pipMode && !showBrandSplash && !launchFlowActive && !WindowInsets.isImeVisible) {
            MedVaultBottomBarHost(
                selected = if (screen == "settings") "home" else screen,
                compact = dockCompact,
                onHome = onHome,
                onVideos = onOpenTelegramLibrary,
                onQBank = onOpenQBank,
                onOffline = onOpenOffline
            )
        }
            }
        }
        }
        }
    Box(Modifier.fillMaxSize()) {
    AnimatedVisibility(
        visible = miniPlayerVisible && screen != "player" && player != null && selectedVideo != null,
        enter = fadeIn(tween(180)) + scaleIn(initialScale = 0.96f, animationSpec = MedVaultMotion.FluidSpring),
        exit = fadeOut(tween(150)),
        modifier = Modifier
            .align(if (tabletLayout) Alignment.BottomEnd else Alignment.BottomCenter)
            .padding(
                start = if (tabletLayout) 16.dp else 12.dp,
                end = if (tabletLayout) 20.dp else 12.dp,
                bottom = (if (tabletLayout) 20.dp else 84.dp) + WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
            )
    ) {
        val activeFile = selectedVideo
        val activePlayer = player
        if (activeFile != null && activePlayer != null) {
            MiniPlayerOverlay(
                activeFile,
                selectedTelegramLecture,
                activePlayer,
                onExpandMiniPlayer,
                onCloseMiniPlayer,
                if (tabletLayout) Modifier.widthIn(max = 420.dp).fillMaxWidth() else Modifier.fillMaxWidth()
            )
        }
    }
    val statusBarInset = WindowInsets.statusBars.union(WindowInsets.displayCutout).getTop(LocalDensity.current)
    Box(
        Modifier.align(Alignment.TopCenter).fillMaxWidth()
            .height(with(LocalDensity.current) { statusBarInset.toDp() } + 32.dp)
            .background(Brush.verticalGradient(colorStops = arrayOf(
                0.0f to Color(0xFF070812).copy(alpha = 0.88f),
                0.55f to Color(0xFF070812).copy(alpha = 0.45f),
                1.0f to Color.Transparent
            )))
    )
    }
    }
}

@Composable
private fun TabletNavigationRail(
    selected: String,
    onHome: () -> Unit,
    onVideos: () -> Unit,
    onQBank: () -> Unit,
    onOffline: () -> Unit
) {
    val entries = listOf(
        Triple("home", "Home", Icons.Default.Home) to onHome,
        Triple("videos", "Lectures", Icons.Default.PlayCircle) to onVideos,
        Triple("qbank", "QBank", Icons.Default.MenuBook) to onQBank,
        Triple("offline", "Offline", Icons.Default.Download) to onOffline
    )
    Surface(
        modifier = Modifier
            .width(92.dp)
            .fillMaxHeight()
            .padding(start = 12.dp, top = 14.dp, bottom = 14.dp)
            .navigationBarsPadding()
            .statusBarsPadding(),
        shape = RoundedCornerShape(30.dp),
        color = Color(0xD91C1C24),
        border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.13f)),
        shadowElevation = 12.dp
    ) {
        Column(
            modifier = Modifier.fillMaxSize().padding(horizontal = 8.dp, vertical = 14.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center
        ) {
            entries.forEach { (entry, action) ->
                val (route, label, icon) = entry
                val active = selected == route
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 5.dp)
                        .clip(RoundedCornerShape(20.dp))
                        .background(if (active) Color.White.copy(alpha = 0.15f) else Color.Transparent)
                        .clickable(onClick = action)
                        .padding(vertical = 12.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    Icon(
                        icon,
                        contentDescription = label,
                        tint = if (active) Color.White else Color.White.copy(alpha = 0.62f),
                        modifier = Modifier.size(26.dp)
                    )
                    Text(
                        label,
                        color = if (active) Color.White else Color.White.copy(alpha = 0.62f),
                        fontSize = 11.sp,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                        maxLines = 1
                    )
                }
            }
        }
    }
}

@Composable
private fun MiniPlayerOverlay(file: DriveItem, lecture: TelegramLecture?, player: ExoPlayer, onExpand: () -> Unit, onClose: () -> Unit, modifier: Modifier = Modifier) {
    var thumbnailPath by remember(lecture?.stableId) { mutableStateOf<String?>(null) }
    val subjectName = lecture?.subjectName?.takeIf { it.isNotBlank() } ?: if (lecture?.topicId == 0) "General" else "Lecture"
    val miniContext = androidx.compose.ui.platform.LocalContext.current
    val haptics = rememberMedVaultHaptics()
    val reducedMotion = rememberReducedMotion()
    val scope = rememberCoroutineScope()
    val swipeOffsetX = remember { Animatable(0f) }

    LaunchedEffect(lecture?.stableId) {
        val activeLecture = lecture ?: return@LaunchedEffect
        val thumbnailId = activeLecture.thumbnailFileId ?: return@LaunchedEffect
        val manager = TelegramAuthManager.getInstance(miniContext)
        TelegramTdLibGuard.requestThumbnail(manager, thumbnailId) { path ->
            thumbnailPath = path
        }
    }
    var playing by remember(player) { mutableStateOf(player.isPlaying) }
    var position by remember(player) { mutableLongStateOf(player.currentPosition.coerceAtLeast(0L)) }
    var duration by remember(player) { mutableLongStateOf(player.duration.takeIf { it > 0L } ?: 0L) }
    DisposableEffect(player) {
        val listener = object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) { playing = isPlaying }
            override fun onPlaybackStateChanged(state: Int) { duration = player.duration.takeIf { it > 0L } ?: 0L; position = player.currentPosition.coerceAtLeast(0L) }
        }
        player.addListener(listener); onDispose { player.removeListener(listener) }
    }
    LaunchedEffect(player, playing) {
        position = player.currentPosition.coerceAtLeast(0L)
        duration = player.duration.takeIf { it > 0L } ?: 0L
        while (playing) {
            kotlinx.coroutines.delay(350)
            position = player.currentPosition.coerceAtLeast(0L)
            duration = player.duration.takeIf { it > 0L } ?: 0L
        }
    }
    val shape = RoundedCornerShape(16.dp)
    val fraction = if (duration > 0L) (position.toFloat() / duration.toFloat()).coerceIn(0f, 1f) else 0f
    val dismissAlpha = (1f - kotlin.math.abs(swipeOffsetX.value) / 380f).coerceIn(0.2f, 1f)
    Box(
        modifier
            .fillMaxWidth()
            .height(60.dp)
            .graphicsLayer {
                translationX = swipeOffsetX.value
                alpha = dismissAlpha
            }
            .pointerInput(onClose) {
                detectHorizontalDragGestures(
                    onDragEnd = {
                        if (kotlin.math.abs(swipeOffsetX.value) > size.width * 0.32f) {
                            haptics(MedVaultHaptics.Kind.LIGHT)
                            onClose()
                        } else {
                            scope.launch {
                                if (reducedMotion) swipeOffsetX.snapTo(0f)
                                else swipeOffsetX.animateTo(0f, MedVaultMotion.SnappySpring)
                            }
                        }
                    },
                    onDragCancel = {
                        scope.launch {
                            if (reducedMotion) swipeOffsetX.snapTo(0f)
                            else swipeOffsetX.animateTo(0f, MedVaultMotion.SnappySpring)
                        }
                    }
                ) { change, dragAmount ->
                    change.consume()
                    scope.launch { swipeOffsetX.snapTo(swipeOffsetX.value + dragAmount) }
                }
            }
            .shadow(14.dp, shape, clip = false)
            .clip(shape)
            .background(Brush.verticalGradient(listOf(Color(0xF0222940), Color(0xF0181A28))))
            .border(1.dp, Brush.linearGradient(listOf(Color.White.copy(alpha = 0.28f), Color(0xFF6B78FF).copy(alpha = 0.16f), Color.White.copy(alpha = 0.06f))), shape)
            .iosPressable(scaleDown = 0.985f, onClick = onExpand)
    ) {
        Row(Modifier.fillMaxSize().padding(horizontal = 10.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.size(56.dp, 34.dp).clip(RoundedCornerShape(8.dp)).background(Brush.linearGradient(listOf(Color(0xFF0A84FF).copy(alpha = 0.42f), Color(0xFF7B2CBF).copy(alpha = 0.38f), Color(0xFF22283A)))), contentAlignment = Alignment.Center) {
                if (thumbnailPath != null) AsyncImage(model = File(thumbnailPath!!), contentDescription = "Lecture thumbnail",
                    modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                else Icon(Icons.Default.PlayCircle, null, tint = Color.White, modifier = Modifier.size(25.dp))
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.Center) {
                Text(file.name, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(if (lecture != null) subjectName else "Now playing", color = Color(0xFFCBD4EA), fontSize = 11.sp, maxLines = 1)
            }
            IconButton(
                onClick = { player.seekTo((player.currentPosition - 10_000L).coerceAtLeast(0L)) },
                modifier = Modifier.size(32.dp)
            ) {
                Icon(Icons.Default.Replay10, "Back 10 seconds", tint = Color.White.copy(alpha = 0.88f), modifier = Modifier.size(19.dp))
            }
            IconButton(onClick = { if (player.isPlaying) player.pause() else player.play() }, modifier = Modifier.size(34.dp)) { Icon(if (playing) Icons.Default.Pause else Icons.Default.PlayArrow, if (playing) "Pause" else "Play", tint = Color.White, modifier = Modifier.size(21.dp)) }
            IconButton(onClick = onClose, modifier = Modifier.size(30.dp)) { Icon(Icons.Default.Close, "Close mini-player", tint = Color.White.copy(alpha = 0.7f), modifier = Modifier.size(18.dp)) }
        }
        Box(Modifier.align(Alignment.BottomStart).fillMaxWidth().height(2.5.dp).background(Color.White.copy(alpha = 0.12f))) { Box(Modifier.fillMaxWidth(fraction).fillMaxHeight().background(Brush.horizontalGradient(listOf(Color(0xFF38BDF8), Color(0xFF0A84FF))))) }
    }
}

@Composable
private fun MedVaultPlaceholderScreen(title: String, subtitle: String, onBack: () -> Unit) {
    Column(Modifier.fillMaxSize().background(Color(0xFFF6F8FB)).padding(22.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) { Icon(Icons.Default.ArrowBack, "Back") }
            Text(title, fontSize = 23.sp, fontWeight = FontWeight.Bold, color = Color(0xFF252A3A))
        }
        Text(subtitle, color = Color(0xFF81889A), fontSize = 14.sp)
    }
}

@Composable
private fun SettingsScreen(
    onBack: () -> Unit,
    onTelegramSettings: () -> Unit
) {
    Column(Modifier.fillMaxSize().background(Brush.linearGradient(listOf(Color(0xFF0B1428), Color(0xFF080B12), Color(0xFF100B1B)))).padding(20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) { Icon(Icons.Default.ArrowBack, "Back") }
            Text("Settings", fontSize = 25.sp, fontWeight = FontWeight.Bold)
        }
        Card(Modifier.fillMaxWidth().medVaultClickable(onClick = onTelegramSettings), colors = CardDefaults.cardColors(containerColor = AppPanel), shape = RoundedCornerShape(18.dp)) {
            Row(Modifier.fillMaxWidth().padding(18.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.Send, null, tint = AppAccent, modifier = Modifier.size(28.dp))
                Spacer(Modifier.width(14.dp))
                Column(Modifier.weight(1f)) {
                    Text("Content account", fontWeight = FontWeight.SemiBold)
                    Text("Account, source groups and lecture library settings", color = AppMuted, fontSize = 12.sp)
                }
                Icon(Icons.Default.ChevronRight, null, tint = AppMuted)
            }
        }
        Spacer(Modifier.weight(1f))
        Text("MedVault  •  Version 1.0", color = AppMuted, fontSize = 12.sp, modifier = Modifier.align(Alignment.CenterHorizontally))
        Text("BY AFTAB", color = AppMuted, fontSize = 10.sp, letterSpacing = 2.sp, modifier = Modifier.align(Alignment.CenterHorizontally))
    }
}

@Composable
private fun GoogleSettingsScreen(
    connected: Boolean,
    activeAccountEmail: String,
    onBack: () -> Unit,
    onConnect: () -> Unit,
    onDisconnect: () -> Unit,
    onBrowseDrive: () -> Unit
) {
    Column(Modifier.fillMaxSize().background(Brush.linearGradient(listOf(Color(0xFF0B1428), Color(0xFF080B12), Color(0xFF100B1B)))).padding(20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) { Icon(Icons.Default.ArrowBack, "Back") }
            Text("Google Drive", fontSize = 24.sp, fontWeight = FontWeight.Bold)
        }
        Text(if (connected) "Connected · $activeAccountEmail" else "Google Drive is not connected", color = AppMuted)
        Button(onClick = onConnect, modifier = Modifier.fillMaxWidth()) { Text(if (connected) "Add / switch Google account" else "Connect Google account") }
        if (connected) TextButton(onClick = onDisconnect, modifier = Modifier.fillMaxWidth()) { Text("Disconnect Google account") }
        OutlinedButton(onClick = onBrowseDrive, modifier = Modifier.fillMaxWidth()) { Icon(Icons.Default.FolderOpen, null); Spacer(Modifier.width(8.dp)); Text("Browse raw Drive") }
    }
}

@Composable
private fun TelegramSettingsScreen(onBack: () -> Unit, onConnect: () -> Unit, onManageGroups: () -> Unit) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val repo = remember { TelegramLibraryRepository(context, TelegramAuthManager.getInstance(context)) }
    val marrow = repo.selectedTitle(MedVaultEdition.M)
    val prep = repo.selectedTitle(MedVaultEdition.P)
    val universal = repo.selectedTitle(MedVaultEdition.U)
    Column(Modifier.fillMaxSize().background(Brush.linearGradient(listOf(Color(0xFF0B1428), Color(0xFF080B12), Color(0xFF100B1B)))).padding(20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") }
            Text("Content account", fontSize = 24.sp, fontWeight = FontWeight.Bold)
        }
        Text("Account and configured content sources", color = AppMuted)
        Text("Edition M", fontWeight = FontWeight.SemiBold)
        Text(marrow ?: "Not configured", color = AppMuted)
        HorizontalDivider(color = AppMuted.copy(alpha = 0.25f))
        Text("Edition P", fontWeight = FontWeight.SemiBold)
        Text(prep ?: "Not configured", color = AppMuted)
        HorizontalDivider(color = AppMuted.copy(alpha = 0.25f))
        Text("Edition U", fontWeight = FontWeight.SemiBold)
        Text(universal ?: "Not configured", color = AppMuted)
        Button(onClick = onConnect, modifier = Modifier.fillMaxWidth()) { Text("Connect / manage account") }
        OutlinedButton(onClick = onManageGroups, modifier = Modifier.fillMaxWidth()) { Text("Change source groups") }
    }
}

@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
private fun TelegramLoginScreen(onBack: () -> Unit) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val manager = remember { TelegramAuthManager.getInstance(context) }
    val authState by manager.state.collectAsState()
    val authError by manager.authError.collectAsState()
    var phone by remember { mutableStateOf("+91") }
    var code by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }

    LaunchedEffect(manager) {
        manager.start()
    }
    LaunchedEffect(authState, authError) {
        busy = false
    }
    BackHandler { onBack() }

    Column(Modifier.fillMaxSize().background(Brush.linearGradient(listOf(Color(0xFF0B1428), Color(0xFF080B12), Color(0xFF100B1B)))).windowInsetsPadding(WindowInsets.statusBars.union(WindowInsets.displayCutout)).padding(22.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = Color.White) }
            Text("Connect account", color = Color.White, fontSize = 23.sp, fontWeight = FontWeight.Bold)
        }
        Text("Sign in to your content account. Authentication is handled locally on this device.", color = Color.White.copy(alpha = 0.62f), fontSize = 13.sp)
        if (!authError.isNullOrBlank()) {
            Card(colors = CardDefaults.cardColors(containerColor = Color(0xFF3A1618))) {
                Text(
                    authError.orEmpty(),
                    color = Color(0xFFFF8A80),
                    fontSize = 13.sp,
                    modifier = Modifier.padding(12.dp)
                )
            }
        }
        when (val state = authState) {
            TelegramAuthManager.State.Starting -> {
                CircularProgressIndicator()
                Text("Starting secure content service…", color = AppMuted)
            }
            TelegramAuthManager.State.WaitingForPhone -> {
                OutlinedTextField(value = phone, onValueChange = { phone = it; manager.clearError() }, modifier = Modifier.fillMaxWidth(), label = { Text("Phone number with country code") }, placeholder = { Text("+919876543210") }, singleLine = true)
                Button(onClick = { busy = true; manager.submitPhoneNumber(phone) }, enabled = !busy && phone.isNotBlank(), modifier = Modifier.fillMaxWidth(), colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0A84FF), contentColor = Color.White)) { Text(if (busy) "Sending…" else "Send login code", color = Color.White) }
            }
            TelegramAuthManager.State.WaitingForCode -> {
                OutlinedTextField(value = code, onValueChange = { code = it; manager.clearError() }, modifier = Modifier.fillMaxWidth(), label = { Text("Login code") }, singleLine = true)
                Button(onClick = { busy = true; manager.submitCode(code) }, enabled = !busy && code.isNotBlank(), modifier = Modifier.fillMaxWidth(), colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0A84FF), contentColor = Color.White)) { Text(if (busy) "Verifying…" else "Verify code", color = Color.White) }
            }
            TelegramAuthManager.State.WaitingForPassword -> {
                OutlinedTextField(value = password, onValueChange = { password = it; manager.clearError() }, modifier = Modifier.fillMaxWidth(), label = { Text("Two-step verification password") }, singleLine = true)
                Button(onClick = { busy = true; manager.submitPassword(password) }, enabled = !busy && password.isNotBlank(), modifier = Modifier.fillMaxWidth(), colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0A84FF), contentColor = Color.White)) { Text(if (busy) "Verifying…" else "Verify password", color = Color.White) }
            }
            is TelegramAuthManager.State.Ready -> {
                Card(colors = CardDefaults.cardColors(containerColor = AppPanel)) {
                    Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(Icons.Default.CheckCircle, null, tint = Color(0xFF4ADE80), modifier = Modifier.size(36.dp))
                        Text("Account connected", color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                        Text("Account verified", color = AppMuted)
                        Text("Your session is stored locally on this device.", color = AppMuted)
                    }
                }
                OutlinedButton(
                    onClick = { busy = true; manager.logout() },
                    enabled = !busy,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text("Sign out", color = Color(0xFFFF8A80))
                }
            }
            is TelegramAuthManager.State.Failed -> {
                Text(state.message, color = Color(0xFFFF8A80))
                Button(onClick = { manager.close(); manager.start() }, colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0A84FF), contentColor = Color.White)) { Text("Retry", color = Color.White) }
            }
            TelegramAuthManager.State.Closed -> {
                Text("Content service closed.", color = AppMuted)
                Button(onClick = { manager.start() }, colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0A84FF), contentColor = Color.White)) { Text("Reconnect", color = Color.White) }
            }
        }
        if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
        Spacer(Modifier.weight(1f))
        OutlinedButton(onClick = onBack, modifier = Modifier.fillMaxWidth(), border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.22f)), colors = ButtonDefaults.outlinedButtonColors(contentColor = Color.White)) { Text("Back to MedVault", color = Color.White) }
    }
}


internal class TelegramLibraryScreenState {
    // Each content mode owns its own scroll position. Sharing one LazyListState
    // between subjects, search results, groups and lecture rows can leave a list
    // at an invalid offset after AnimatedContent swaps its dataset.
    val groupsListState = LazyListState()
    val subjectsListState = LazyListState()
    val searchResultsListState = LazyListState()
    val lecturesListState = LazyListState()
    var loadedEdition: MedVaultEdition? = null
    var loadedRepo: TelegramLibraryRepository? = null
    var topicsLoadedFor: MedVaultEdition? = null
    val authState = mutableStateOf<TelegramAuthManager.State>(TelegramAuthManager.State.Starting)
    val repo = mutableStateOf<TelegramLibraryRepository?>(null)
    val groups = mutableStateOf<List<TelegramSourceCandidate>>(emptyList())
    val topics = mutableStateOf<List<TelegramForumTopic>>(emptyList())
    val messages = mutableStateOf<List<org.drinkless.tdlib.TdApi.Message>>(emptyList())
    val hasMoreMessages = mutableStateOf(false)
    val topic = mutableStateOf<TelegramForumTopic?>(null)
    val titleM = mutableStateOf<String?>(null)
    val titleP = mutableStateOf<String?>(null)
    val titleU = mutableStateOf<String?>(null)
    val busy = mutableStateOf(false)
    val status = mutableStateOf<String?>(null)
    val error = mutableStateOf<String?>(null)
    val topicSearch = mutableStateOf("")
    val topicMessagesCache = mutableStateOf<Map<String, List<org.drinkless.tdlib.TdApi.Message>>>(emptyMap())
    val editionSearchResults = mutableStateOf<Map<MedVaultEdition, List<Pair<String, TelegramLecture>>>>(emptyMap())
    val editionSearchLoading = mutableStateOf(false)
    val editionSearchLoaded = mutableStateOf<MedVaultEdition?>(null)
    val lectureFilter = mutableStateOf("all")
    var lastScrolledTopicKey: String? = null

    private val topicRequestGeneration = java.util.concurrent.atomic.AtomicLong(0L)
    private val editionSearchGeneration = java.util.concurrent.atomic.AtomicLong(0L)

    fun beginTopicRequest(): Long = topicRequestGeneration.incrementAndGet()

    fun beginEditionSearch(): Long = editionSearchGeneration.incrementAndGet()

    fun isCurrentEditionSearch(requestId: Long): Boolean =
        requestId == editionSearchGeneration.get()

    fun isCurrentTopicRequest(requestId: Long): Boolean =
        requestId == topicRequestGeneration.get()

    fun cancelTopicRequest() {
        topicRequestGeneration.incrementAndGet()
    }

    fun cachedTopicMessages(key: String): List<org.drinkless.tdlib.TdApi.Message>? {
        val cached = topicMessagesCache.value[key] ?: return null
        val refreshed = LinkedHashMap(topicMessagesCache.value)
        refreshed.remove(key)
        refreshed[key] = cached
        topicMessagesCache.value = refreshed
        return cached
    }

    fun cacheTopicMessages(key: String, messages: List<org.drinkless.tdlib.TdApi.Message>) {
        // Do not retain unusually large histories. The active screen can still
        // display them; reopening simply performs a fresh progressive load.
        if (messages.size > MAX_CACHED_MESSAGES_PER_TOPIC) {
            if (key in topicMessagesCache.value) {
                topicMessagesCache.value = LinkedHashMap(topicMessagesCache.value).apply { remove(key) }
            }
            return
        }

        val updated = LinkedHashMap(topicMessagesCache.value)
        updated.remove(key)
        updated[key] = messages
        while (
            updated.size > MAX_CACHED_TOPICS ||
            updated.values.sumOf { it.size } > MAX_CACHED_MESSAGES_TOTAL
        ) {
            val eldestKey = updated.keys.firstOrNull() ?: break
            updated.remove(eldestKey)
        }
        topicMessagesCache.value = updated
    }

    private companion object {
        const val MAX_CACHED_TOPICS = 5
        const val MAX_CACHED_MESSAGES_PER_TOPIC = 800
        const val MAX_CACHED_MESSAGES_TOTAL = 4000
    }
}

@Composable
private fun TelegramLibraryScreen(onBack: () -> Unit, onConnect: () -> Unit, onPlayLecture: (TelegramLecture) -> Unit, onDownloadLecture: (TelegramLecture) -> Unit, downloadedLectures: List<DownloadedLecture>, downloadWorkItems: List<WorkInfo>, setupMode: Boolean, onManageSources: () -> Unit = {}, onProfile: () -> Unit = onManageSources, activeEdition: MedVaultEdition, onEditionChange: (MedVaultEdition) -> Unit = {}, state: TelegramLibraryScreenState, progressRevision: Int, onDeleteOffline: (DownloadedLecture) -> Unit, watchRecords: List<WatchRecord> = emptyList()) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val floodWaitUntilMs by TelegramTdLibGuard.floodWaitUntilMs.collectAsState()
    var floodWaitRemaining by remember { mutableLongStateOf(0L) }
    LaunchedEffect(floodWaitUntilMs) {
        while (true) {
            val rem = TelegramTdLibGuard.remainingWaitSeconds()
            floodWaitRemaining = rem
            if (rem <= 0L) break
            kotlinx.coroutines.delay(1000L)
        }
    }
    DisposableEffect(state) {
        onDispose { state.cancelTopicRequest() }
    }
    var authState by state.authState
    var repo by state.repo
    var groups by state.groups
    var topics by state.topics
    var messages by state.messages
    var hasMoreMessages by state.hasMoreMessages
    var topic by state.topic
    var titleM by state.titleM
    var titleP by state.titleP
    var titleU by state.titleU
    var busy by state.busy
    var status by state.status
    var error by state.error
    var topicSearch by state.topicSearch
    var editionSearchResults by state.editionSearchResults
    var editionSearchLoading by state.editionSearchLoading
    var editionSearchLoaded by state.editionSearchLoaded
    var searchRetryGeneration by remember { mutableIntStateOf(0) }
    var pendingDeleteLecture by remember { mutableStateOf<DownloadedLecture?>(null) }
    var editionMenuExpanded by remember { mutableStateOf(false) }
    val pinPreferences = remember(context) {
        context.getSharedPreferences("medvault_pinned_lecture_subjects", android.content.Context.MODE_PRIVATE)
    }
    var pinnedSubjectKeys by remember { mutableStateOf<Set<String>>(emptySet()) }
    fun subjectPinKey(subject: TelegramForumTopic): String =
        "${activeEdition.name}:${subject.chatId}:${subject.topicId}"
    LaunchedEffect(activeEdition, topics, pinPreferences) {
        pinnedSubjectKeys = topics.asSequence()
            .map(::subjectPinKey)
            .filter { pinPreferences.getBoolean(it, false) }
            .toSet()
    }
    fun toggleSubjectPin(subject: TelegramForumTopic) {
        val key = subjectPinKey(subject)
        val shouldPin = key !in pinnedSubjectKeys
        pinnedSubjectKeys = if (shouldPin) pinnedSubjectKeys + key else pinnedSubjectKeys - key
        pinPreferences.edit().putBoolean(key, shouldPin).apply()
    }
    // Keep a small LRU of completed subject histories. A generation token owns
    // each request so callbacks from a screen we have left cannot mutate it.
    val openTopic: (TelegramForumTopic) -> Unit = { selected ->
        val requestId = state.beginTopicRequest()
        topic = selected
        topicSearch = ""
        error = null
        val cacheKey = "${selected.chatId}:${selected.topicId}"
        val cachedMessages = state.cachedTopicMessages(cacheKey)
        val hasDiskLectures = repo?.cachedLecturesForTopic(selected)?.isNotEmpty() == true
        if (cachedMessages != null) {
            messages = cachedMessages
            busy = false
            hasMoreMessages = false
        } else {
            messages = emptyList()
            busy = !hasDiskLectures
            hasMoreMessages = false
        }
        val sourceRepo = repo
        if (sourceRepo == null) {
            busy = false
            if (cachedMessages == null) error = "Video library is not ready yet. Try again."
        } else {
            // Render cached history immediately, then refresh quietly in the background.
            sourceRepo.loadTopicMessagesProgressively(
                selected,
                shouldContinue = { state.isCurrentTopicRequest(requestId) },
                onPage = { page ->
                    if (state.isCurrentTopicRequest(requestId)) {
                        messages = page
                        if (page.isNotEmpty()) state.cacheTopicMessages(cacheKey, page)
                    }
                },
                onComplete = { result ->
                    if (state.isCurrentTopicRequest(requestId)) {
                        busy = false
                        result.onSuccess {
                            messages = it
                            state.cacheTopicMessages(cacheKey, it)
                        }.onFailure {
                            if (cachedMessages == null) error = it.message
                        }
                    }
                }
            )
        }
    }

    val visibleTopics = remember(topics, topicSearch, pinnedSubjectKeys, activeEdition) {
        topics.filter { it.name.contains(topicSearch.trim(), ignoreCase = true) }
            .sortedByDescending { subjectPinKey(it) in pinnedSubjectKeys }
    }


    LaunchedEffect(Unit) {
        val auth = TelegramAuthManager.getInstance(context)
        auth.start()
        if (repo == null) repo = TelegramLibraryRepository(context, auth)
        auth.state.collect { authState = it }
    }
    LaunchedEffect(repo) {
        repo?.let {
            titleM = it.selectedTitle(MedVaultEdition.M)
            titleP = it.selectedTitle(MedVaultEdition.P)
            titleU = it.selectedTitle(MedVaultEdition.U)
        }
    }
    LaunchedEffect(topicSearch, topic, repo, activeEdition, authState, topics, searchRetryGeneration) {
        // Invalidate callbacks from an older query immediately. TDLib requests are
        // callback-based and can outlive a cancelled Compose effect.
        val searchId = state.beginEditionSearch()
        val query = topicSearch.trim()
        val sourceRepo = repo
        if (topic != null || query.isBlank() || authState !is TelegramAuthManager.State.Ready ||
            sourceRepo == null || sourceRepo.selectedChatId(activeEdition) == null ||
            editionSearchLoaded == activeEdition || topics.isEmpty()
        ) {
            editionSearchLoading = false
            return@LaunchedEffect
        }

        // Debounce typing so a multi-character query does not launch one full
        // Telegram history scan per keystroke.
        kotlinx.coroutines.delay(350L)
        if (!state.isCurrentEditionSearch(searchId)) return@LaunchedEffect

        editionSearchLoading = true
        error = null
        val collected = mutableListOf<Pair<String, TelegramLecture>>()

        fun finishSearch(failure: String? = null) {
            if (!state.isCurrentEditionSearch(searchId)) return
            editionSearchLoading = false
            if (failure == null) {
                editionSearchResults = editionSearchResults + (activeEdition to collected.toList())
                editionSearchLoaded = activeEdition
                error = null
            } else {
                editionSearchLoaded = null
                error = failure
            }
        }

        fun loadTopicAt(index: Int) {
            if (!state.isCurrentEditionSearch(searchId)) return
            if (index >= topics.size) {
                finishSearch()
                return
            }
            val currentTopic = topics[index]
            sourceRepo.loadAllTopicMessages(currentTopic) { result ->
                if (!state.isCurrentEditionSearch(searchId)) return@loadAllTopicMessages
                result.onSuccess { page ->
                    collected += sourceRepo.extractLectures(currentTopic, page)
                        .map { currentTopic.name to it }
                    loadTopicAt(index + 1)
                }.onFailure {
                    // Stop at the first failed topic. Continuing would turn one
                    // timeout into a long chain of additional timeouts.
                    finishSearch(it.message ?: "Could not search this edition. Retry.")
                }
            }
        }
        loadTopicAt(0)
    }
    LaunchedEffect(topic?.chatId, topic?.topicId) {
        val currentTopic = topic
        if (currentTopic != null) {
            val key = "${currentTopic.chatId}:${currentTopic.topicId}"
            if (state.lastScrolledTopicKey != key) {
                state.lastScrolledTopicKey = key
                state.lecturesListState.scrollToItem(0)
            }
        }
    }
    val isTabletWide = LocalConfiguration.current.screenWidthDp >= 840 && !setupMode && topics.isNotEmpty() && topicSearch.isBlank()
    val backProgress = remember { Animatable(0f) }
    PredictiveBackHandler(enabled = (topic != null && !isTabletWide) || topicSearch.isNotBlank()) { progress ->
        try {
            progress.collect { event -> backProgress.snapTo(event.progress) }
            when {
                topicSearch.isNotBlank() -> topicSearch = ""
                topic != null && !isTabletWide -> {
                    state.cancelTopicRequest()
                    topic = null
                    messages = emptyList()
                    busy = false
                    topicSearch = ""
                }
                else -> {
                    state.cancelTopicRequest()
                    onBack()
                }
            }
            backProgress.animateTo(0f, spring(dampingRatio = 0.88f, stiffness = 520f))
        } catch (cancelled: CancellationException) {
            backProgress.animateTo(0f, spring(dampingRatio = 0.88f, stiffness = 520f))
            throw cancelled
        }
    }
    val activeTitle = when (activeEdition) {
        MedVaultEdition.M -> titleM
        MedVaultEdition.P -> titleP
        else -> titleU
    }
    var editionLoadGeneration by remember { mutableIntStateOf(0) }
    LaunchedEffect(repo, activeEdition) {
        val sourceRepo = repo
        if (state.loadedEdition != activeEdition || state.loadedRepo !== sourceRepo) {
            state.loadedEdition = activeEdition
            state.loadedRepo = sourceRepo
            state.topicsLoadedFor = null
            editionLoadGeneration++
            state.cancelTopicRequest()
            topic = null
            messages = emptyList()
            hasMoreMessages = false
            topicSearch = ""
            editionSearchLoading = false
            editionSearchLoaded = null
            topics = emptyList()
            error = null
            busy = authState is TelegramAuthManager.State.Starting
        }
    }
    LaunchedEffect(authState) {
        if (authState is TelegramAuthManager.State.Starting) {
            kotlinx.coroutines.delay(12_000L)
            if (authState is TelegramAuthManager.State.Starting) {
                error = "Content account connection timed out. Retry the connection."
                busy = false
            }
        }
    }
    LaunchedEffect(repo, activeEdition, authState, editionLoadGeneration) {
        val sourceRepo = repo ?: return@LaunchedEffect
        if (topics.isEmpty()) {
            val persisted = sourceRepo.readPersistedTopicsForEdition(activeEdition)
            if (persisted.isNotEmpty()) topics = persisted
        }
        if (authState !is TelegramAuthManager.State.Ready) {
            busy = authState is TelegramAuthManager.State.Starting && topics.isEmpty()
            return@LaunchedEffect
        }
        if (sourceRepo.selectedChatId(activeEdition) == null) {
            busy = false
            return@LaunchedEffect
        }
        if (state.topicsLoadedFor == activeEdition) {
            busy = false
            return@LaunchedEffect
        }
        val generation = editionLoadGeneration
        busy = topics.isEmpty()
        error = null
        sourceRepo.loadTopics(activeEdition) { result ->
            if (editionLoadGeneration == generation) {
                busy = false
                result.onSuccess {
                    topics = it
                    state.topicsLoadedFor = activeEdition
                }.onFailure {
                    if (topics.isEmpty()) {
                        error = it.message ?: "Could not load subjects."
                        state.topicsLoadedFor = null
                    }
                }
            }
        }
    }
    Column(
        Modifier.fillMaxSize()
            .graphicsLayer {
                val progress = backProgress.value
                translationX = size.width * 0.20f * progress
                scaleX = 1f - 0.035f * progress
                scaleY = 1f - 0.035f * progress
                alpha = 1f - 0.08f * progress
            }
            .windowInsetsPadding(WindowInsets.statusBars.union(WindowInsets.displayCutout))
            .padding(horizontal = 16.dp, vertical = 14.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = {
                if (topic != null && !isTabletWide) {
                    state.cancelTopicRequest()
                    topic = null
                    messages = emptyList()
                    busy = false
                    topicSearch = ""
                } else {
                    state.cancelTopicRequest()
                    onBack()
                }
            }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back", tint = MedVaultIOS.textPrimary) }
            Text(topic?.name ?: "Video Library", Modifier.weight(1f), color = Color.White,
                fontSize = 25.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (authState is TelegramAuthManager.State.Ready) {
                IconButton(
                    enabled = !busy,
                    onClick = {
                        val sourceRepo = repo ?: return@IconButton
                        val open = topic
                        if (open != null) {
                            val requestId = state.beginTopicRequest()
                            busy = true
                            error = null
                            sourceRepo.loadAllTopicMessages(open, forceFullRefresh = true, shouldContinue = { state.isCurrentTopicRequest(requestId) }) { result ->
                                if (state.isCurrentTopicRequest(requestId)) {
                                    busy = false
                                    result.onSuccess {
                                        messages = it
                                        state.cacheTopicMessages("${open.chatId}:${open.topicId}", it)
                                    }.onFailure { error = it.message ?: "Could not refresh lectures." }
                                }
                            }
                        } else {
                            val generation = editionLoadGeneration
                            busy = true
                            error = null
                            sourceRepo.loadTopics(activeEdition, forceRefresh = true) { result ->
                                if (editionLoadGeneration == generation) {
                                    busy = false
                                    result.onSuccess {
                                        topics = it
                                        state.topicsLoadedFor = activeEdition
                                    }.onFailure { error = it.message ?: "Could not refresh subjects." }
                                }
                            }
                        }
                    }
                ) {
                    Icon(Icons.Default.Refresh, "Refresh library", tint = MedVaultIOS.textPrimary)
                }
            }
            if (topic == null) {
                Box {
                    Surface(
                        modifier = Modifier.height(32.dp).iosPressable(scaleDown = 0.94f) { editionMenuExpanded = true },
                        shape = CircleShape, color = Color(0xF2181A28),
                        border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.18f))
                    ) {
                        Text("Edition ${activeEdition.name}", modifier = Modifier.padding(horizontal = 10.dp, vertical = 7.dp),
                            color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                    }
                    DropdownMenu(
                        expanded = editionMenuExpanded,
                        onDismissRequest = { editionMenuExpanded = false },
                        containerColor = Color(0xF2181A28),
                        shape = RoundedCornerShape(16.dp),
                        modifier = Modifier.border(1.dp, Color.White.copy(alpha = 0.18f), RoundedCornerShape(16.dp))
                    ) {
                        listOf(MedVaultEdition.M, MedVaultEdition.P, MedVaultEdition.U).forEach { edition ->
                            DropdownMenuItem(
                                text = { Text("Edition ${edition.name}", color = Color.White) },
                                onClick = { editionMenuExpanded = false; onEditionChange(edition) },
                                leadingIcon = { if (activeEdition == edition) Icon(Icons.Default.Check, null, tint = Color(0xFF0A84FF)) }
                            )
                        }
                    }
                }
                Spacer(Modifier.width(7.dp))
                Surface(
                    modifier = Modifier.size(34.dp).iosPressable(scaleDown = 0.92f, onClick = onProfile),
                    shape = CircleShape, color = Color(0xF2181A28),
                    border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.18f))
                ) {
                    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        Icon(Icons.Default.PersonOutline, "Profile and library settings", tint = Color.White, modifier = Modifier.size(18.dp))
                    }
                }
            }
        }
        if (authState is TelegramAuthManager.State.Ready) {
            OutlinedTextField(
                value = topicSearch,
                onValueChange = { topicSearch = it },
                modifier = Modifier.fillMaxWidth(),
                singleLine = true,
                placeholder = {
                    Text("Search", color = AppMuted)
                },
                leadingIcon = { Icon(Icons.Default.Search, null, tint = AppMuted) },
                trailingIcon = {
                    if (topicSearch.isNotEmpty()) {
                        IconButton(onClick = { topicSearch = "" }) {
                            Icon(Icons.Default.Close, "Clear search", tint = AppMuted)
                        }
                    }
                },
                shape = CircleShape,
                colors = OutlinedTextFieldDefaults.colors(
                    focusedBorderColor = Color.White.copy(alpha = 0.24f),
                    unfocusedBorderColor = Color.White.copy(alpha = 0.16f),
                    focusedContainerColor = Color.White.copy(alpha = 0.08f),
                    unfocusedContainerColor = Color.White.copy(alpha = 0.08f),
                    focusedTextColor = Color.White,
                    unfocusedTextColor = Color.White,
                    cursorColor = Color(0xFF78AFFF)
                )
            )
        }
        if (floodWaitRemaining > 0L) {
            Row(
                Modifier
                    .fillMaxWidth()
                    .liquidGlassCard(14.dp, Color(0xFFFF9F0A))
                    .padding(horizontal = 13.dp, vertical = 9.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(9.dp)
            ) {
                Icon(Icons.Default.PauseCircle, null, tint = Color(0xFFFF9F0A), modifier = Modifier.size(18.dp))
                Text(
                    "Library cooling down — resuming in ${floodWaitRemaining}s",
                    color = Color(0xFFFFD580),
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Medium
                )
            }
        }
        val isTabletMasterDetail = LocalConfiguration.current.screenWidthDp >= 840 && !setupMode && topics.isNotEmpty() && topicSearch.isBlank()
        LaunchedEffect(isTabletMasterDetail, visibleTopics) {
            if (isTabletMasterDetail && topic == null) {
                visibleTopics.firstOrNull()?.let(openTopic)
            }
        }
        Row(Modifier.weight(1f).fillMaxWidth()) {
            if (isTabletMasterDetail) {
                Column(Modifier.width(292.dp).fillMaxHeight().padding(end = 12.dp)) {
                    Row(Modifier.fillMaxWidth().padding(bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text("SUBJECTS", color = Color(0xFF9299AA), fontSize = 11.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.4.sp)
                        Spacer(Modifier.weight(1f))
                        Text("${visibleTopics.size}", color = Color(0xFF9299AA), fontSize = 11.sp)
                    }
                    LazyColumn(
                        state = state.subjectsListState,
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                        contentPadding = androidx.compose.foundation.layout.PaddingValues(bottom = 24.dp)
                    ) {
                        items(visibleTopics, key = { it.topicId }) { item ->
                            val selected = topic?.topicId == item.topicId
                            val isPinned = subjectPinKey(item) in pinnedSubjectKeys
                            Card(
                                Modifier.fillMaxWidth()
                                    .iosPressable(scaleDown = 0.98f) { openTopic(item) },
                                colors = CardDefaults.cardColors(
                                    containerColor = if (selected) Color(0xFF0A84FF).copy(alpha = 0.16f) else MedVaultIOS.bgSurfacePrimary
                                ),
                                shape = RoundedCornerShape(16.dp),
                                border = androidx.compose.foundation.BorderStroke(
                                    if (selected) 1.2.dp else 0.75.dp,
                                    if (selected) Color(0xFF0A84FF).copy(alpha = 0.65f) else MedVaultIOS.borderHairline
                                )
                            ) {
                                Row(
                                    Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 11.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                                ) {
                                    Text(
                                        item.name,
                                        Modifier.weight(1f),
                                        color = Color.White,
                                        fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                                        fontSize = 13.sp,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis
                                    )
                                    IconButton(
                                        onClick = { toggleSubjectPin(item) },
                                        modifier = Modifier.size(28.dp)
                                    ) {
                                        Icon(
                                            Icons.Default.PushPin,
                                            contentDescription = if (isPinned) "Unpin" else "Pin",
                                            tint = if (isPinned) Color(0xFF78AFFF) else Color(0xFF9299AA).copy(alpha = 0.65f),
                                            modifier = Modifier.size(15.dp)
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
                Box(Modifier.width(1.dp).fillMaxHeight().background(Color.White.copy(alpha = 0.08f)))
                Spacer(Modifier.width(14.dp))
            }
        AnimatedContent(
            modifier = Modifier.weight(1f).fillMaxHeight(),
            targetState = topic,
            transitionSpec = {
                val enteringFromRight = targetState != null
                val offsetMotion = LiquidMotion.NavigationOffset
                (fadeIn(animationSpec = tween(180)) +
                    slideInHorizontally(animationSpec = offsetMotion) { width -> if (enteringFromRight) width else -width } +
                    scaleIn(initialScale = 0.985f, animationSpec = MedVaultMotion.FluidSpring)) togetherWith
                    (fadeOut(animationSpec = tween(200)) +
                    slideOutHorizontally(animationSpec = offsetMotion) { width -> if (enteringFromRight) -width / 4 else width / 4 })
            },
            label = "subject_collection_transition"
        ) { targetTopic ->
            Column(Modifier.fillMaxSize()) {
        if ((authState == TelegramAuthManager.State.Starting ||
            ((authState as? TelegramAuthManager.State.Failed)?.message?.let(::isTdLibInitializationError) == true)) && topics.isEmpty() && error == null) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                repeat(5) { SkeletonBox(Modifier.fillMaxWidth().height(76.dp), cornerRadius = 18.dp) }
            }
        } else if (authState !is TelegramAuthManager.State.Ready && topics.isEmpty()) {
            if (error != null) {
                Card(Modifier.fillMaxWidth().liquidGlassCard(18.dp), colors = CardDefaults.cardColors(containerColor = Color.Transparent)) {
                    Row(Modifier.fillMaxWidth().padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text("Couldn't load library", Modifier.weight(1f), color = Color.White, fontWeight = FontWeight.SemiBold)
                        Surface(color = Color(0xFF0A84FF), shape = CircleShape, modifier = Modifier.clickable { onConnect() }) {
                            Text("Retry", Modifier.padding(horizontal = 16.dp, vertical = 8.dp), color = Color.White, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
            } else {
                Text("Content account is not connected.", color = AppMuted)
                Button(onClick = onConnect) { Text("Connect account") }
            }
        } else if (targetTopic == null && setupMode) {
            Card(colors = CardDefaults.cardColors(containerColor = AppPanel)) {
                Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Edition " + activeEdition.name, fontWeight = FontWeight.Bold)
                    Text(activeTitle ?: "No forum group assigned", color = AppMuted)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Button(enabled = !busy, onClick = {
                            busy = true; error = null; status = null
                            repo?.discoverForumSources { result ->
                                busy = false
                                result.onSuccess { groups = it; status = "Found " + it.size + " forum group(s)." }.onFailure { error = it.message }
                            }
                        }) { Text("Find groups") }
                        OutlinedButton(enabled = !busy && activeTitle != null, onClick = {
                            busy = true; error = null
                            repo?.loadTopics(activeEdition) { result ->
                                busy = false
                                result.onSuccess { topics = it; status = "Loaded " + it.size + " subjects." }.onFailure { error = it.message }
                            }
                        }) { Text("Open subjects") }
                    }
                }
            }
            status?.let { Text(it, color = AppMuted, fontSize = 12.sp) }
            error?.takeUnless(::isTdLibInitializationError)?.let { Text(it, color = Color(0xFFFF8A80), fontSize = 12.sp) }
            if (groups.isNotEmpty()) {
                Text("FORUM GROUPS", color = AppAccent, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                LazyColumn(state = state.groupsListState, modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp), contentPadding = androidx.compose.foundation.layout.PaddingValues(bottom = 104.dp)) {
                    items(groups, key = { it.chatId }) { group ->
                        Card(colors = CardDefaults.cardColors(containerColor = AppPanel)) {
                            Row(Modifier.fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                                Text(group.title, Modifier.weight(1f))
                                TextButton(onClick = {
                                    runCatching { repo?.assignSource(activeEdition, group) }
                                        .onSuccess {
                                            when (activeEdition) {
                                                MedVaultEdition.M -> titleM = group.title
                                                MedVaultEdition.P -> titleP = group.title
                                                else -> titleU = group.title
                                            }
                                            status = "Assigned " + group.title
                                            error = null
                                        }.onFailure { error = it.message }
                                }) { Text("Assign") }
                            }
                        }
                    }
                }
            } else if (topics.isNotEmpty()) {
                Text("SUBJECTS", color = AppAccent, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                LazyColumn(state = state.subjectsListState, modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp), contentPadding = androidx.compose.foundation.layout.PaddingValues(bottom = 104.dp)) {
                    items(visibleTopics, key = { it.topicId }) { item ->
                        val accents = listOf(Color(0xFF0A84FF), Color(0xFFFF6B8A), Color(0xFF38BDF8), Color(0xFFBF5AF2), Color(0xFF30D158), Color(0xFFFF9F0A))
                        val accent = accents[(item.name.hashCode().ushr(1)) % accents.size]
                        Card(Modifier.animateItem().fillMaxWidth().liquidGlassCard(18.dp).iosPressable { openTopic(item) },
                            colors = CardDefaults.cardColors(containerColor = Color.Transparent), shape = RoundedCornerShape(18.dp), border = null) {
                            Row(Modifier.fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Box(Modifier.size(46.dp).clip(RoundedCornerShape(14.dp)).background(accent.copy(alpha = 0.16f))
                                    .border(0.8.dp, accent.copy(alpha = 0.38f), RoundedCornerShape(14.dp)), contentAlignment = Alignment.Center) {
                                    Icon(Icons.Default.MenuBook, null, tint = accent, modifier = Modifier.size(23.dp))
                                }
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                    Text(item.name, color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
                                    Text("Subject collection", color = Color.White.copy(alpha = 0.62f), fontSize = 12.sp)
                                }
                                Icon(Icons.Default.ChevronRight, null, tint = Color.White.copy(alpha = 0.48f), modifier = Modifier.size(18.dp))
                            }
                        }
                    }
                }
            } else {
                Spacer(Modifier.weight(1f))
                Text("Configure your two video editions in Profile & Settings, then browse their subject topics.", color = AppMuted, fontSize = 13.sp)
            }
        } else if (targetTopic == null) {
            if (topicSearch.isNotBlank()) {
                val query = topicSearch.trim()
                val results = remember(editionSearchResults, activeEdition, query) {
                    editionSearchResults[activeEdition].orEmpty().filter { (_, lecture) ->
                        lecture.title.contains(query, ignoreCase = true) ||
                            lecture.fileName.contains(query, ignoreCase = true) ||
                            lecture.caption.contains(query, ignoreCase = true)
                    }
                }
                if (error != null) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(error.orEmpty(), Modifier.weight(1f), color = Color(0xFFFF8A80), fontSize = 12.sp)
                        TextButton(onClick = { error = null; searchRetryGeneration++ }) { Text("Retry") }
                    }
                }
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("VIDEOS", color = Color(0xFF9299AA), fontSize = 11.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.4.sp)
                    Spacer(Modifier.weight(1f))
                    Text(if (editionSearchLoading) "Searching…" else "${results.size} results", color = Color(0xFF9299AA), fontSize = 11.sp)
                }
                LazyColumn(state = state.searchResultsListState, modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp),
                    contentPadding = androidx.compose.foundation.layout.PaddingValues(bottom = 104.dp)) {
                    items(results, key = { it.second.stableId }) { (subjectName, lecture) ->
                        Card(
                            Modifier.fillMaxWidth().medVaultClickable { onPlayLecture(lecture) },
                            colors = CardDefaults.cardColors(containerColor = Color(0xB51A263B)),
                            shape = RoundedCornerShape(17.dp),
                            border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.08f))
                        ) {
                            Row(Modifier.fillMaxWidth().padding(horizontal = 13.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(11.dp)) {
                                Icon(Icons.Default.PlayCircle, null, tint = Color(0xFF78AFFF), modifier = Modifier.size(27.dp))
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                    Text(lecture.title, color = Color.White, fontWeight = FontWeight.SemiBold,
                                        fontSize = 13.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                    Text(subjectName, color = Color(0xFF9299AA), fontSize = 10.sp,
                                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                                LiquidBookmarkButton(contentId = "video:${lecture.stableId}", title = lecture.title, contentType = "video", sourceEdition = activeEdition)
                                IconButton(onClick = { onDownloadLecture(lecture) }) {
                                    Icon(Icons.Default.Download, "Download", tint = Color(0xFF9299AA), modifier = Modifier.size(19.dp))
                                }
                            }
                        }
                    }
                    if (results.isEmpty() && !editionSearchLoading && error == null) item {
                        Text("No videos match this search.", color = Color(0xFF9299AA), fontSize = 13.sp,
                            modifier = Modifier.fillMaxWidth().padding(vertical = 22.dp))
                    }
                    if (editionSearchLoading && results.isEmpty()) item {
                        Row(Modifier.fillMaxWidth().padding(vertical = 22.dp), horizontalArrangement = Arrangement.Center,
                            verticalAlignment = Alignment.CenterVertically) {
                            CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp, color = Color(0xFF78AFFF))
                            Spacer(Modifier.width(9.dp))
                            Text("Searching this edition…", color = Color(0xFF9299AA), fontSize = 12.sp)
                        }
                    }
                }
            } else {
            error?.let {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(it, Modifier.weight(1f), color = Color(0xFFFF8A80), fontSize = 12.sp)
                    TextButton(onClick = { editionLoadGeneration++ }) { Text("Retry") }
                }
            }
            if (repo?.selectedChatId(activeEdition) == null) {
                Card(colors = CardDefaults.cardColors(containerColor = AppPanel)) {
                    Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                        Text("No source configured for the selected edition.", fontWeight = FontWeight.SemiBold)
                        Text("Choose its group in Profile & Settings.", color = AppMuted, fontSize = 12.sp)
                        Button(onClick = onManageSources) { Text("Configure source") }
                    }
                }
            }
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("SUBJECTS", color = Color(0xFF9299AA), fontSize = 11.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.4.sp)
                Spacer(Modifier.weight(1f))
                if (!busy) Text("${visibleTopics.size} subjects", color = Color(0xFF9299AA), fontSize = 11.sp)
            }
            LazyColumn(state = state.subjectsListState, modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp), contentPadding = androidx.compose.foundation.layout.PaddingValues(bottom = 104.dp)) {
                items(visibleTopics, key = { it.topicId }) { item ->
                    val interactionSource = remember { MutableInteractionSource() }
                    val pressed by interactionSource.collectIsPressedAsState()
                    val cardScale by animateFloatAsState(
                        targetValue = if (pressed) 0.985f else 1f,
                        animationSpec = spring(dampingRatio = 0.78f, stiffness = 700f),
                        label = "subject_card_press"
                    )
                    val isPinned = subjectPinKey(item) in pinnedSubjectKeys
                    Card(
                        Modifier.fillMaxWidth()
                            .graphicsLayer { scaleX = cardScale; scaleY = cardScale }
                            .clickable(interactionSource = interactionSource, indication = null) {
                                openTopic(item)
                            },
                        colors = CardDefaults.cardColors(
                            containerColor = MedVaultIOS.bgSurfacePrimary
                        ),
                        shape = RoundedCornerShape(18.dp),
                        border = androidx.compose.foundation.BorderStroke(0.75.dp, MedVaultIOS.borderHairline)
                    ) {
                        Row(
                            Modifier.fillMaxWidth().padding(horizontal = 15.dp, vertical = 14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(13.dp)
                        ) {
                            Box(
                                Modifier.size(43.dp).background(MedVaultIOS.bgSurfaceSecondary, RoundedCornerShape(12.dp)),
                                contentAlignment = Alignment.Center
                            ) {
                                Icon(Icons.Default.MenuBook, null, tint = listOf(Color(0xFF0A84FF), Color(0xFFFF375F), Color(0xFF38BDF8), Color(0xFFBF5AF2), Color(0xFF30D158), Color(0xFFFF9F0A))[(item.name.hashCode().ushr(1)) % 6], modifier = Modifier.size(21.dp))
                            }
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text(item.name, color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 15.sp,
                                    maxLines = 2, overflow = TextOverflow.Ellipsis)
                                
                            }
                            IconButton(
                                onClick = { toggleSubjectPin(item) },
                                modifier = Modifier.size(36.dp).background(
                                    if (isPinned) Color(0xFF78AFFF).copy(alpha = 0.14f)
                                    else Color.White.copy(alpha = 0.035f),
                                    CircleShape
                                )
                            ) {
                                Icon(
                                    Icons.Default.PushPin,
                                    contentDescription = if (isPinned) "Unpin subject" else "Pin subject to top",
                                    tint = if (isPinned) Color(0xFF78AFFF) else Color(0xFF9299AA),
                                    modifier = Modifier.size(18.dp)
                                )
                            }
                            Icon(Icons.Default.ChevronRight, null, tint = Color(0xFF9299AA), modifier = Modifier.size(20.dp))
                        }
                    }
                }
                if (visibleTopics.isEmpty() && busy && error == null) {
                    items(5) { SkeletonBox(Modifier.fillMaxWidth().height(76.dp), cornerRadius = 18.dp) }
                }
                if (visibleTopics.isEmpty() && !busy && error == null) {
                    item {
                        Text(if (topicSearch.isNotBlank()) "No subjects match this search." else "No subjects found in this source.",
                            color = Color(0xFF9299AA), fontSize = 13.sp,
                            modifier = Modifier.fillMaxWidth().padding(vertical = 22.dp))
                    }
                }
            }
            }
        } else {
            val lectures = remember(targetTopic, messages, repo) {
                targetTopic?.let { selected ->
                    if (messages.isNotEmpty()) {
                        messages.mapNotNull { TelegramLecture.fromMessage(selected.chatId, selected.topicId, it, selected.name) }
                    } else {
                        repo?.cachedLecturesForTopic(selected).orEmpty()
                    }
                }.orEmpty().distinctBy { it.stableId }.sortedBy { it.messageId }
            }
            error?.let { message ->
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(message, Modifier.weight(1f), color = Color(0xFFFF8A80), fontSize = 12.sp)
                    TextButton(onClick = { topic?.let(openTopic) }) { Text("Retry") }
                }
            }
            var lectureFilter by state.lectureFilter
            val watchById = remember(watchRecords, progressRevision) {
                watchRecords.associateBy { it.fileId }
            }
            val localPositionsById = remember(progressRevision) {
                val prefs = context.getSharedPreferences("telegram_playback_local", android.content.Context.MODE_PRIVATE)
                prefs.all.mapNotNull { (k, v) -> (v as? Long)?.let { k to it } }.toMap()
            }
            val downloadedIds = remember(downloadedLectures) {
                downloadedLectures.filter { File(it.localPath).isFile }.map { it.fileId }.toSet()
            }
            LiquidGlassCategoryRail(
                options = listOf(
                    "all" to "All",
                    "unwatched" to "Unwatched",
                    "in_progress" to "In progress",
                    "completed" to "Completed",
                    "downloaded" to "Downloaded"
                ),
                selectedId = lectureFilter,
                onSelect = { lectureFilter = it },
                modifier = Modifier.fillMaxWidth().padding(bottom = 6.dp)
            )
            val filteredLectures = remember(lectures, topicSearch, lectureFilter, watchById, localPositionsById, downloadedIds) {
                val query = topicSearch.trim()
                val byQuery = if (query.isEmpty()) lectures else lectures.filter { it.title.contains(query, ignoreCase = true) }
                when (lectureFilter) {
                    "unwatched" -> byQuery.filter {
                        val rec = watchById[it.stableId]
                        val pos = localPositionsById[it.stableId] ?: 0L
                        (rec == null || (!rec.completed && rec.positionMs <= 0L)) && pos <= 0L
                    }
                    "in_progress" -> byQuery.filter {
                        val rec = watchById[it.stableId]
                        val pos = localPositionsById[it.stableId] ?: 0L
                        (rec != null && !rec.completed && rec.positionMs > 0L) || (rec == null && pos > 0L)
                    }
                    "completed" -> byQuery.filter { watchById[it.stableId]?.completed == true }
                    "downloaded" -> byQuery.filter { it.stableId in downloadedIds }
                    else -> byQuery
                }
            }
            Row(
                Modifier.fillMaxWidth().padding(top = 2.dp, bottom = 2.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text("LECTURES", color = Color(0xFF9299AA), fontSize = 11.sp,
                    fontWeight = FontWeight.Bold, letterSpacing = 1.5.sp)
                Spacer(Modifier.weight(1f))
                if (!busy && error == null) Text("${filteredLectures.size} lectures", color = Color(0xFF9299AA), fontSize = 11.sp)
                else if (busy) Text("Loading…", color = Color(0xFF9299AA), fontSize = 11.sp)
            }
            LazyColumn(state = state.lecturesListState, modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(0.dp),
                contentPadding = androidx.compose.foundation.layout.PaddingValues(bottom = 104.dp)
            ) {
                items(filteredLectures, key = { it.stableId }, contentType = { "lecture" }) { lecture ->
                    val playedPositionMs = localPositionsById[lecture.stableId] ?: 0L
                    val progressFraction = if (lecture.durationSeconds > 0) (playedPositionMs.toFloat() / (lecture.durationSeconds * 1000f)).coerceIn(0f, 1f) else 0f
                    val displayTitle = remember(lecture.title) { lecture.title.replace(Regex("\\.(mp4|mkv|webm|mov)$", RegexOption.IGNORE_CASE), "") }
                    var thumbnailPath by remember(lecture.thumbnailFileId) { mutableStateOf<String?>(null) }
                    LaunchedEffect(lecture.thumbnailFileId) {
                        val thumbnailId = lecture.thumbnailFileId ?: return@LaunchedEffect
                        val auth = TelegramAuthManager.getInstance(context)
                        TelegramTdLibGuard.requestThumbnail(auth, thumbnailId) { localPath ->
                            thumbnailPath = localPath
                        }
                    }
                    val offlineCopy = remember(downloadedLectures, lecture.stableId) {
                        downloadedLectures.firstOrNull { it.source == "telegram" && it.fileId == lecture.stableId }
                            ?.takeIf { File(it.localPath).isFile }
                    }
                    val downloadWork = remember(downloadWorkItems, lecture.stableId) {
                        downloadWorkItems.firstOrNull {
                            "medvault_telegram_id_" + lecture.stableId in it.tags
                        }
                    }
                    val downloadProgress = downloadWork?.progress?.getInt("progress", 0)?.coerceIn(0, 100) ?: 0
                    Row(
                        Modifier.fillMaxWidth().padding(vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                    Column(
                        Modifier.weight(1f).medVaultClickable { onPlayLecture(lecture) }
                    ) {
                        Row(
                            Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(14.dp)
                        ) {
                            Box(
                                Modifier.width(108.dp).aspectRatio(16f / 9f)
                                    .clip(RoundedCornerShape(11.dp))
                                    .background(Color(0xFF17243A))
                                    .border(1.dp, Color.White.copy(alpha = 0.10f), RoundedCornerShape(11.dp)),
                                contentAlignment = Alignment.Center
                            ) {
                                if (thumbnailPath != null) {
                                    AsyncImage(
                                        model = File(thumbnailPath!!),
                                        contentDescription = displayTitle,
                                        contentScale = androidx.compose.ui.layout.ContentScale.Crop,
                                        modifier = Modifier.fillMaxSize().clip(RoundedCornerShape(11.dp))
                                    )
                                } else {
                                    Icon(Icons.Default.MenuBook, null, tint = Color(0xFF78AFFF), modifier = Modifier.size(27.dp))
                                }
                                Box(
                                    Modifier.align(Alignment.Center).size(29.dp)
                                        .background(Color.Black.copy(alpha = 0.52f), RoundedCornerShape(50)),
                                    contentAlignment = Alignment.Center
                                ) {
                                    Icon(Icons.Default.PlayArrow, "Play lecture", tint = Color.White, modifier = Modifier.size(20.dp))
                                }
                                if (progressFraction > 0f) {
                                    Box(Modifier.align(Alignment.BottomStart).fillMaxWidth().height(3.dp).background(Color.White.copy(alpha = 0.20f))) {
                                        Box(Modifier.fillMaxWidth(progressFraction).fillMaxHeight().background(Color(0xFF78AFFF)))
                                    }
                                }
                            }
                            Column(
                                Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(7.dp)
                            ) {
                                Text(
                                    displayTitle,
                                    color = Color(0xFFF5F6FA),
                                    fontWeight = FontWeight.SemiBold,
                                    fontSize = 14.sp,
                                    lineHeight = 19.sp,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis
                                )
                                val isCompleted = watchById[lecture.stableId]?.completed == true
                                val pct = (progressFraction * 100f).toInt().coerceIn(0, 100)
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                                ) {
                                    Text(
                                        if (lecture.durationSeconds > 0) formatDurationSeconds(lecture.durationSeconds.toLong()) else "Video lecture",
                                        color = Color(0xFF9299AA),
                                        fontSize = 12.sp,
                                        fontWeight = FontWeight.Medium
                                    )
                                    if (isCompleted) {
                                        Text(
                                            "• Watched",
                                            color = Color(0xFF63D6B0),
                                            fontSize = 11.sp,
                                            fontWeight = FontWeight.SemiBold
                                        )
                                    } else if (pct in 1..99) {
                                        Text(
                                            "• $pct%",
                                            color = Color(0xFF78AFFF),
                                            fontSize = 11.sp,
                                            fontWeight = FontWeight.SemiBold
                                        )
                                    }
                                }
                            }
                        }
                    }
                    if (offlineCopy != null) {
                        IconButton(
                            onClick = { pendingDeleteLecture = offlineCopy },
                            modifier = Modifier.size(42.dp)
                        ) {
                            Icon(Icons.Default.DeleteOutline, "Delete offline copy", tint = Color(0xFFFF8A80))
                        }
                    }
                    IconButton(
                        onClick = { if (offlineCopy == null && downloadWork?.state != WorkInfo.State.RUNNING && downloadWork?.state != WorkInfo.State.ENQUEUED && downloadWork?.state != WorkInfo.State.BLOCKED) onDownloadLecture(lecture) },
                        enabled = offlineCopy == null && downloadWork?.state != WorkInfo.State.RUNNING && downloadWork?.state != WorkInfo.State.ENQUEUED && downloadWork?.state != WorkInfo.State.BLOCKED,
                        modifier = Modifier.size(42.dp)
                            .background(Color.White.copy(alpha = 0.045f), RoundedCornerShape(50))
                            .border(1.dp, Color.White.copy(alpha = 0.09f), RoundedCornerShape(50))
                    ) {
                        when {
                            offlineCopy != null -> Icon(Icons.Default.CheckCircle, "Available offline", tint = Color(0xFF63D6B0))
                            downloadWork?.state == WorkInfo.State.RUNNING || downloadWork?.state == WorkInfo.State.ENQUEUED -> {
                                androidx.compose.material3.CircularProgressIndicator(
                                    progress = { downloadProgress / 100f },
                                    modifier = Modifier.size(21.dp),
                                    strokeWidth = 2.dp,
                                    color = Color(0xFF78AFFF),
                                    trackColor = Color.White.copy(alpha = 0.10f)
                                )
                            }
                            downloadWork?.state == WorkInfo.State.FAILED -> Icon(Icons.Default.Refresh, "Retry download", tint = Color(0xFFFFA66B))
                            else -> Icon(Icons.Default.Download, "Download for offline", tint = Color.White.copy(alpha = 0.72f))
                        }
                    }
                    LiquidBookmarkButton(contentId = "video:${lecture.stableId}", title = displayTitle, contentType = "video", sourceEdition = activeEdition)
                    }
                    androidx.compose.material3.HorizontalDivider(
                        modifier = Modifier.padding(start = 134.dp),
                        color = Color.White.copy(alpha = 0.075f),
                        thickness = 0.7.dp
                    )
                }
                if (filteredLectures.isEmpty() && !busy && error == null) {
                    item {
                        Text(
                            if (topicSearch.isNotBlank()) "No lectures match this search."
                            else "No video lectures are available in this subject yet.",
                            color = Color(0xFF9299AA),
                            fontSize = 13.sp,
                            modifier = Modifier.fillMaxWidth().padding(vertical = 24.dp)
                        )
                    }
                }
                if (filteredLectures.isEmpty() && busy) {
                    items(5) { SkeletonBox(Modifier.fillMaxWidth().height(92.dp), cornerRadius = 18.dp) }
                }
            }

        }
            }
        }
        }
    }
    pendingDeleteLecture?.let { lecture ->
        AlertDialog(
            onDismissRequest = { pendingDeleteLecture = null },
            title = { Text("Delete offline copy?") },
            text = { Text(lecture.name) },
            confirmButton = {
                TextButton(onClick = {
                    onDeleteOffline(lecture)
                    pendingDeleteLecture = null
                }) { Text("Delete", color = Color(0xFFFF8A80)) }
            },
            dismissButton = {
                TextButton(onClick = { pendingDeleteLecture = null }) { Text("Cancel") }
            }
        )
    }
}

// =============================================================
// VIDEOS SUBJECT DASHBOARD
// =============================================================

@Composable
private fun VideosDashboard(
    subjectFolders: List<DriveItem>,
    loading: Boolean,
    status: String,
    history: List<WatchRecord>,
    downloadedCount: Int,
    connected: Boolean,
    activeAccountEmail: String,
    menu: Boolean,
    onMenu: (Boolean) -> Unit,
    onConnect: () -> Unit,
    onDisconnect: () -> Unit,
    onSearch: (String) -> Unit,
    onOpenSubject: (DriveItem) -> Unit,
    onRawDrive: () -> Unit,
    onDownloads: () -> Unit,
    onContinue: () -> Unit,
    onHistory: () -> Unit,
    onTelegram: () -> Unit,
    onSettings: () -> Unit
) {
    var query by remember { mutableStateOf("") }
    var searchExpanded by remember { mutableStateOf(false) }
    val subjects = remember(subjectFolders) {
        subjectFolders.sortedBy { it.name.lowercase() }
    }
    val lightBg = Color(0xFFF4F5F5)
    val cyan = Color(0xFF62C5D5)
    val ink = Color(0xFF62686A)
    val muted = Color(0xFF858B8D)

    Column(
        Modifier
            .fillMaxSize()
            .background(lightBg)
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(cyan)
                .padding(horizontal = 16.dp, vertical = 13.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onSettings) {
                Icon(Icons.Default.Settings, "Settings", tint = Color.White, modifier = Modifier.size(27.dp))
            }
            Column(
                modifier = Modifier.weight(1f),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Text(
                    "MedVault Videos",
                    color = Color.White,
                    fontSize = 21.sp,
                    fontWeight = FontWeight.Bold,
                    maxLines = 1
                )
                Text(
                    "Version 1.0 by Aftab",
                    color = Color.White.copy(alpha = 0.88f),
                    fontSize = 10.sp,
                    letterSpacing = 0.5.sp
                )
            }
            IconButton(onClick = { searchExpanded = !searchExpanded }) {
                Icon(Icons.Default.Search, "Search", tint = Color.White, modifier = Modifier.size(30.dp))
            }
        }

        if (searchExpanded) {
            Row(
                Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    modifier = Modifier.weight(1f),
                    singleLine = true,
                    placeholder = { Text("Search") },
                    leadingIcon = { Icon(Icons.Default.Search, null) },
                    shape = RoundedCornerShape(14.dp)
                )
                IconButton(
                    onClick = { if (query.isNotBlank()) onSearch(query.trim()) },
                    enabled = query.isNotBlank()
                ) {
                    Icon(Icons.Default.ArrowForward, "Search")
                }
            }
        }

        Column(
            Modifier
                .weight(1f)
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
        ) {
            Spacer(Modifier.height(14.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedButton(
                    onClick = onDownloads,
                    modifier = Modifier.weight(1f),
                    shape = RoundedCornerShape(12.dp),
                    colors = ButtonDefaults.outlinedButtonColors(contentColor = ink)
                ) {
                    Icon(Icons.Default.CloudDownload, null, tint = cyan)
                    Spacer(Modifier.width(7.dp))
                    Text("Downloaded ($downloadedCount)")
                }
                OutlinedButton(
                    onClick = onContinue,
                    modifier = Modifier.weight(1f),
                    shape = RoundedCornerShape(12.dp),
                    colors = ButtonDefaults.outlinedButtonColors(contentColor = ink)
                ) {
                    Icon(Icons.Default.VideoLibrary, null, tint = cyan)
                    Spacer(Modifier.width(7.dp))
                    Text("Continue")
                }
            }

            Spacer(Modifier.height(20.dp))
            Spacer(Modifier.height(20.dp))
            Row(
                Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text("SUBJECTS", color = muted, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                Spacer(Modifier.weight(1f))
             }

            when {
                loading && subjects.isEmpty() -> {
                    Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(color = cyan)
                    }
                }
                subjects.isEmpty() -> {
                    Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            Icon(Icons.Default.CloudOff, null, tint = muted, modifier = Modifier.size(42.dp))
                            Spacer(Modifier.height(10.dp))
                            Text(status, color = ink)
                            Spacer(Modifier.height(8.dp))
                        }
                    }
                }
                else -> {
                    LazyVerticalGrid(
                        columns = GridCells.Fixed(2),
                        modifier = Modifier.weight(1f),
                        contentPadding = PaddingValues(bottom = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp)
                    ) {
                        gridItems(subjects, key = { it.id }) { subject ->
                            val icon = when {
                                subject.isSharedDriveRoot -> Icons.Default.Cloud
                                subject.name.contains("anatom", true) -> Icons.Default.AccessibilityNew
                                subject.name.contains("biochem", true) -> Icons.Default.Science
                                subject.name.contains("physio", true) -> Icons.Default.Favorite
                                subject.name.contains("pharma", true) -> Icons.Default.Medication
                                subject.name.contains("micro", true) -> Icons.Default.Biotech
                                subject.name.contains("path", true) -> Icons.Default.BubbleChart
                                subject.name.contains("medicine", true) -> Icons.Default.MedicalServices
                                subject.name.contains("surgery", true) -> Icons.Default.MedicalInformation
                                subject.name.contains("ophthalm", true) -> Icons.Default.VideoLibrary
                                subject.name.contains("ent", true) -> Icons.Default.VideoLibrary
                                subject.name.contains("psychi", true) -> Icons.Default.Favorite
                                subject.name.contains("radiol", true) -> Icons.Default.Favorite
                                else -> Icons.Default.VideoLibrary
                            }
                            AnimatedVisibility(
                                visible = true,
                                enter = fadeIn() + scaleIn(initialScale = 0.94f)
                            ) {
                                Card(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .animateContentSize()
                                        .medVaultClickable { onOpenSubject(subject) },
                                    shape = RoundedCornerShape(18.dp),
                                    colors = CardDefaults.cardColors(containerColor = Color.White),
                                    elevation = CardDefaults.cardElevation(defaultElevation = 3.dp)
                                ) {
                                    Column {
                                    Box(
                                        Modifier
                                            .fillMaxWidth()
                                            .height(112.dp)
                                            .background(Color(0xFFE5E7E7)),
                                        contentAlignment = Alignment.Center
                                    ) {
                                        Box(
                                            Modifier
                                                .size(76.dp)
                                                .background(Color(0xFFEFFAFF), RoundedCornerShape(50)),
                                            contentAlignment = Alignment.Center
                                        ) {
                                            Icon(icon, null, tint = cyan, modifier = Modifier.size(38.dp))
                                        }
                                    }
                                    Column(Modifier.padding(12.dp)) {
                                        Text(
                                            subject.name,
                                            color = ink,
                                            fontWeight = FontWeight.SemiBold,
                                            fontSize = 16.sp,
                                            maxLines = 2,
                                            minLines = 1,
                                            overflow = TextOverflow.Ellipsis
                                        )
                                        Spacer(Modifier.height(5.dp))
                                        Text(if (subject.isSharedDriveRoot) "Open Shared Drive" else "Open subject", color = muted, fontSize = 12.sp)
                                        Spacer(Modifier.height(10.dp))
                                        Box(
                                            Modifier
                                                .fillMaxWidth()
                                                .height(5.dp)
                                                .background(Color(0xFFEAF5F7), RoundedCornerShape(5.dp))
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        }

        NavigationBar(
            containerColor = Color.White,
            contentColor = cyan,
            tonalElevation = 8.dp
        ) {
            NavigationBarItem(
                selected = true,
                onClick = { },
                icon = { Icon(Icons.Default.VideoLibrary, contentDescription = null) },
                label = { Text("Videos") },
                alwaysShowLabel = true
            )
            NavigationBarItem(
                selected = false,
                onClick = onTelegram,
                icon = { Icon(Icons.Default.Send, contentDescription = null) },
                label = { Text("Content account") },
                alwaysShowLabel = true
            )
        }
    }
}

// =============================================================
// DASHBOARD
// =============================================================

@Composable
private fun Dashboard(
    connected: Boolean,
    authBusy: Boolean,
    status: String,
    menu: Boolean,
    onMenu: (Boolean) -> Unit,
    onConnect: () -> Unit,
    onDisconnect: () -> Unit,
    onBrowse: () -> Unit,
    onHistory: () -> Unit,
    onContinue: () -> Unit,
    onDownloads: () -> Unit,
    onSettings: () -> Unit,
    downloadCount: Int,
    activeDownloadCount: Int
) {
    Column(
        Modifier
            .fillMaxSize()
            .padding(20.dp)
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(Modifier.weight(1f)) {
                Text(
                    "MEDVAULT",
                    color = AppAccent,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Bold,
                    letterSpacing = 2.sp
                )

                Text(
                    "Your study library",
                    fontSize = 26.sp,
                    fontWeight = FontWeight.Bold
                )

                Text(
                    "MedVault by Aftab",
                    color = AppMuted,
                    fontSize = 12.sp
                )
            }

            IconButton(onClick = onSettings) {
                Icon(Icons.Default.Settings, "Settings", tint = AppAccent, modifier = Modifier.size(30.dp))
            }
        }

        Spacer(Modifier.height(24.dp))

        Card(
            colors = CardDefaults.cardColors(
                containerColor = AppPanel
            ),
            shape = RoundedCornerShape(20.dp)
        ) {
            Column(Modifier.padding(20.dp)) {
                Text(
                    "YOUR NEET PG LIBRARY",
                    color = AppAccent,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Bold
                )

                Spacer(Modifier.height(8.dp))

                Text(
                    "Your lectures, in one place",
                    fontSize = 21.sp,
                    fontWeight = FontWeight.SemiBold
                )

                Spacer(Modifier.height(6.dp))

                Text(
                    when {
                        connected -> status
                        authBusy -> "Checking Google account access…"
                        else -> "Connect a library to browse lectures."
                    },
                    color = AppMuted,
                    fontSize = 13.sp
                )

                Spacer(Modifier.height(14.dp))

                Button(
                    onClick = onBrowse,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Icon(Icons.Default.FolderOpen, null)
                    Spacer(Modifier.width(8.dp))
                    Text("Browse subjects")
                }
            }
        }

        Spacer(Modifier.height(22.dp))

        Text(
            "LIBRARY",
            color = AppMuted,
            fontSize = 11.sp,
            fontWeight = FontWeight.Bold,
            letterSpacing = 1.5.sp
        )

        Spacer(Modifier.height(10.dp))

        DashboardTile(
            Icons.Default.Folder,
            "Browse subjects",
            "Explore folders and lectures",
            onBrowse
        )

        DashboardTile(
            Icons.Default.PlayCircle,
            "Continue watching",
            "Resume unfinished lectures",
            onContinue
        )

        DashboardTile(
            Icons.Default.History,
            "Watch history",
            "Recently played lectures",
            onHistory
        )

        DashboardTile(
            Icons.Default.CloudDownload,
            "Download Manager",
            "$activeDownloadCount active · $downloadCount offline",
            onDownloads
        )
    }
}

@Composable
private fun DashboardTile(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    title: String,
    subtitle: String,
    onClick: () -> Unit
) {
    Card(
        Modifier
            .fillMaxWidth()
            .padding(bottom = 9.dp)
            .medVaultClickable { onClick() },
        colors = CardDefaults.cardColors(
            containerColor = AppPanel
        ),
        shape = RoundedCornerShape(16.dp)
    ) {
        Row(
            Modifier.padding(16.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Icon(
                icon,
                null,
                tint = AppAccent,
                modifier = Modifier.size(25.dp)
            )

            Column(
                Modifier
                    .padding(start = 14.dp)
                    .weight(1f)
            ) {
                Text(
                    title,
                    fontWeight = FontWeight.SemiBold
                )

                Text(
                    subtitle,
                    color = AppMuted,
                    fontSize = 12.sp
                )
            }

            Icon(
                Icons.Default.ChevronRight,
                null,
                tint = AppMuted
            )
        }
    }
}

// =============================================================
// HISTORY SCREEN
// =============================================================

@Composable
private fun HistoryScreen(
    title: String,
    records: List<WatchRecord>,
    onBack: () -> Unit,
    onOpen: (WatchRecord) -> Unit
) {
    Column(
        Modifier
            .fillMaxSize()
            .padding(16.dp)
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onBack) {
                Icon(
                    Icons.Default.ArrowBack,
                    "Back",
                    tint = AppAccent
                )
            }

            Text(
                title,
                fontSize = 21.sp,
                fontWeight = FontWeight.Bold
            )
        }

        if (records.isEmpty()) {
            Box(
                Modifier.fillMaxSize(),
                contentAlignment = Alignment.Center
            ) {
                Text(
                    "No lectures here yet.",
                    color = AppMuted
                )
            }
        } else {
            LazyColumn(
                verticalArrangement = Arrangement.spacedBy(9.dp)
            ) {
                items(
                    records,
                    key = { it.fileId }
                ) { record ->

                    Card(
                        Modifier
                            .fillMaxWidth()
                            .medVaultClickable { onOpen(record) },
                        colors = CardDefaults.cardColors(
                            containerColor = AppPanel
                        )
                    ) {
                        Column(Modifier.padding(15.dp)) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Icon(
                                    if (record.completed) {
                                        Icons.Default.CheckCircle
                                    } else {
                                        Icons.Default.PlayCircle
                                    },
                                    null,
                                    tint = AppAccent
                                )

                                Text(
                                    record.name,
                                    Modifier
                                        .padding(start = 10.dp)
                                        .weight(1f),
                                    fontWeight = FontWeight.SemiBold,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }

                            Spacer(Modifier.height(10.dp))

                            val progress =
                                if (record.durationMs > 0L) {
                                    (
                                        record.positionMs.toFloat() /
                                            record.durationMs.toFloat()
                                        ).coerceIn(0f, 1f)
                                } else {
                                    0f
                                }

                            LinearProgressIndicator(
                                progress = { progress },
                                modifier = Modifier.fillMaxWidth(),
                                color = AppAccent
                            )

                            Spacer(Modifier.height(6.dp))

                            Text(
                                if (record.completed) {
                                    "Completed"
                                } else {
                                    "${formatTime(record.positionMs)} / ${formatTime(record.durationMs)}"
                                },
                                color = AppMuted,
                                fontSize = 11.sp
                            )
                        }
                    }
                }
            }
        }
    }
}

// =============================================================
// DRIVE BROWSER
// =============================================================

@Composable
private fun DriveBrowser(
    items: List<DriveItem>,
    folderName: String,
    canGoBack: Boolean,
    loading: Boolean,
    status: String,
    onBack: () -> Unit,
    onRefresh: () -> Unit,
    onGlobalSearch: (String) -> Unit,
    onFolder: (DriveItem) -> Unit,
    onFile: (DriveItem) -> Unit,
    onDownload: (DriveItem) -> Unit,
    onHome: () -> Unit
) {
    var searchQuery by remember { mutableStateOf("") }
    val lightBg = Color(0xFFF4F5F5)
    val cyan = Color(0xFF62C5D5)
    val ink = Color(0xFF62686A)
    val muted = Color(0xFF858B8D)

    Column(
        Modifier
            .fillMaxSize()
            .background(lightBg)
            .padding(horizontal = 16.dp, vertical = 10.dp)
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onHome) {
                Icon(Icons.Default.Home, "Videos home", tint = cyan)
            }
            if (canGoBack) {
                IconButton(onClick = onBack) {
                    Icon(Icons.Default.ArrowBack, "Parent folder", tint = cyan)
                }
            }
            Column(Modifier.weight(1f)) {
                Text(
                    folderName,
                    color = ink,
                    fontSize = 20.sp,
                    fontWeight = FontWeight.Bold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Text(
                    "Version 1.0 by Aftab",
                    color = muted,
                    fontSize = 11.sp
                )
            }
            IconButton(onClick = onRefresh, enabled = !loading) {
                Icon(Icons.Default.Refresh, "Refresh", tint = cyan)
            }
        }

        if (loading) {
            LinearProgressIndicator(
                Modifier.fillMaxWidth(),
                color = cyan
            )
        }

        OutlinedTextField(
            value = searchQuery,
            onValueChange = { searchQuery = it },
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 8.dp),
            singleLine = true,
            placeholder = { Text("Search") },
            leadingIcon = {
                Icon(Icons.Default.Search, contentDescription = null, tint = muted)
            },
            trailingIcon = {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (searchQuery.isNotEmpty()) {
                        IconButton(onClick = {
                            searchQuery = ""
                            onRefresh()
                        }) {
                            Icon(Icons.Default.Close, "Clear search", tint = muted)
                        }
                    }
                    IconButton(
                        onClick = { if (searchQuery.isNotBlank()) onGlobalSearch(searchQuery.trim()) },
                        enabled = searchQuery.isNotBlank() && !loading
                    ) {
                        Icon(Icons.Default.Search, "Search all Google Drive", tint = cyan)
                    }
                }
            },
            shape = RoundedCornerShape(16.dp),
            colors = OutlinedTextFieldDefaults.colors(
                focusedTextColor = ink,
                unfocusedTextColor = ink,
                focusedBorderColor = cyan,
                unfocusedBorderColor = Color(0xFFB8BEC0),
                focusedPlaceholderColor = muted,
                unfocusedPlaceholderColor = muted
            )
        )

        Text(
            if (folderName == "Drive search") "${items.size} results across Drive"
            else "${items.size} items in this folder",
            color = muted,
            fontSize = 12.sp,
            modifier = Modifier.padding(start = 4.dp, top = 10.dp, bottom = 8.dp)
        )

        if (!loading && items.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Icon(Icons.Default.FolderOff, null, tint = muted, modifier = Modifier.size(44.dp))
                    Spacer(Modifier.height(8.dp))
                    Text(
                        if (folderName == "Drive search") "No matching files found across Google Drive." else "No items found.",
                        color = ink
                    )
                    Text(status, color = muted, fontSize = 12.sp)
                }
            }
        } else {
            LazyVerticalGrid(
                columns = GridCells.Fixed(2),
                modifier = Modifier.weight(1f),
                contentPadding = PaddingValues(top = 4.dp, bottom = 18.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)
            ) {
                gridItems(items, key = { it.id }) { item ->
                    val folder = item.mimeType == FOLDER_MIME
                    val isVideo = !folder && (
                        item.mimeType.startsWith("video/") ||
                            listOf(".mp4", ".mkv", ".webm", ".mov").any {
                                item.name.endsWith(it, true)
                            }
                        )
                    val tileIcon = when {
                        folder -> Icons.Default.Folder
                        isVideo -> Icons.Default.VideoLibrary
                        item.mimeType.contains("pdf", true) -> Icons.Default.PictureAsPdf
                        item.mimeType.contains("audio", true) -> Icons.Default.AudioFile
                        else -> Icons.Default.InsertDriveFile
                    }
                    Card(
                        modifier = Modifier
                            .fillMaxWidth()
                            .animateContentSize()
                            .clickable(enabled = !loading) {
                                if (folder) onFolder(item) else onFile(item)
                            },
                        shape = RoundedCornerShape(18.dp),
                        colors = CardDefaults.cardColors(containerColor = Color.White),
                        elevation = CardDefaults.cardElevation(defaultElevation = 3.dp)
                    ) {
                        Column {
                            Box(
                                Modifier
                                    .fillMaxWidth()
                                    .height(112.dp)
                                    .background(Color(0xFFE5E7E7)),
                                contentAlignment = Alignment.Center
                            ) {
                                Box(
                                    Modifier
                                        .size(76.dp)
                                        .background(Color(0xFFEFFAFF), RoundedCornerShape(50)),
                                    contentAlignment = Alignment.Center
                                ) {
                                    Icon(tileIcon, null, tint = cyan, modifier = Modifier.size(40.dp))
                                }
                            }
                            Column(Modifier.padding(12.dp)) {
                                Text(
                                    item.name,
                                    color = ink,
                                    fontWeight = FontWeight.SemiBold,
                                    fontSize = 15.sp,
                                    maxLines = 2,
                                    minLines = 2,
                                    overflow = TextOverflow.Ellipsis
                                )
                                Spacer(Modifier.height(5.dp))
                                Text(
                                    when {
                                        folder -> "Open folder"
                                        item.size != null -> "${if (isVideo) "Video" else "File"} · ${formatDriveSize(item.size)}"
                                        isVideo -> "Video lecture"
                                        else -> "Open file"
                                    },
                                    color = muted,
                                    fontSize = 12.sp,
                                    maxLines = 1
                                )
                                Spacer(Modifier.height(10.dp))
                                Row(
                                    Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Box(
                                        Modifier
                                            .weight(1f)
                                            .height(5.dp)
                                            .background(Color(0xFFEAF5F7), RoundedCornerShape(5.dp))
                                    )
                                    if (isVideo) {
                                        IconButton(
                                            onClick = { onDownload(item) },
                                            enabled = !loading,
                                            modifier = Modifier.size(32.dp)
                                        ) {
                                            Icon(
                                                Icons.Default.Download,
                                                contentDescription = "Download ${item.name}",
                                                tint = cyan
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private fun formatDriveSize(bytes: Long): String {
    if (bytes < 1024L) return "$bytes B"
    val kb = bytes / 1024.0
    if (kb < 1024.0) return String.format(java.util.Locale.US, "%.1f KB", kb)
    val mb = kb / 1024.0
    if (mb < 1024.0) return String.format(java.util.Locale.US, "%.1f MB", mb)
    return String.format(java.util.Locale.US, "%.2f GB", mb / 1024.0)
}

// =============================================================
// VIDEO PLAYER
// =============================================================

@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
private fun VideoScreen(
    file: DriveItem,
    player: ExoPlayer,
    fullscreen: Boolean,
    pipMode: Boolean,
    onClose: () -> Unit,
    onMinimize: () -> Unit,
    onFullscreen: () -> Unit,
    onPip: () -> Unit,
    onProgress: (Long, Long) -> Unit,
    lecture: TelegramLecture? = null,
    onSelectLecture: (TelegramLecture) -> Unit = {},
    watchRecords: List<WatchRecord> = emptyList(),
    activeEdition: MedVaultEdition = MedVaultEdition.M,
    onDownloadLecture: (TelegramLecture) -> Unit = {},
    activeDownloads: List<ActiveDownload> = emptyList(),
    downloadedLectures: List<DownloadedLecture> = emptyList(),
    onMarkComplete: (TelegramLecture, Boolean) -> Unit = { _, _ -> },
    onOpenPdf: (File, String) -> Unit = { _, _ -> }
) {
    val context = LocalContext.current
    val activity = remember(context) { context as? Activity }
    val audioManager = remember(context) {
        context.getSystemService(android.content.Context.AUDIO_SERVICE) as AudioManager
    }
    val workspaceScroll = rememberScrollState()
    var playing by remember(player) { mutableStateOf(player.isPlaying) }
    var playbackError by remember(player) { mutableStateOf<androidx.media3.common.PlaybackException?>(null) }
    var position by remember(player) { mutableLongStateOf(player.currentPosition.coerceAtLeast(0L)) }
    var duration by remember(player) { mutableLongStateOf(player.duration.takeIf { it > 0L } ?: 0L) }
    var isSeeking by remember(player) { mutableStateOf(false) }
    var speed by remember(player) { mutableFloatStateOf(player.playbackParameters.speed) }
    var controlsVisible by remember(player) { mutableStateOf(true) }
    var settingsExpanded by remember { mutableStateOf(false) }
    var touchLocked by remember { mutableStateOf(false) }
    var unlockPillVisible by remember { mutableStateOf(false) }
    var tempBoostActive by remember { mutableStateOf(false) }
    var savedSpeedBeforeBoost by remember { mutableFloatStateOf(1f) }
    var skipSilence by remember(player) { mutableStateOf(player.skipSilenceEnabled) }
    var loopStartMs by remember(lecture?.stableId) { mutableStateOf<Long?>(null) }
    var loopEndMs by remember(lecture?.stableId) { mutableStateOf<Long?>(null) }
    var splitPdfPair by remember(lecture?.stableId) { mutableStateOf<Pair<File, String>?>(null) }
    var seekHudText by remember { mutableStateOf<String?>(null) }
    var hudMode by remember { mutableStateOf<String?>(null) } // "brightness" | "volume"
    var hudLevel by remember { mutableFloatStateOf(0.5f) }
    var hudSeq by remember { mutableIntStateOf(0) }
    var seekSeq by remember { mutableIntStateOf(0) }
    val hapticView = LocalView.current
    val toast = LocalLiquidToast.current
    var activePlayerView by remember { mutableStateOf<PlayerView?>(null) }
    var captureRevision by remember(lecture?.stableId) { mutableIntStateOf(0) }
    val configuration = LocalConfiguration.current
    val isTabletDevice = configuration.smallestScreenWidthDp >= 600
    val isTabletLandscape = !fullscreen && !pipMode && configuration.screenWidthDp >= 840 && lecture != null
    val isTabletPortrait = !fullscreen && !pipMode && isTabletDevice && configuration.screenWidthDp in 600..839 && lecture != null
    val timestampMarkersMs = remember(lecture?.stableId, position / 3000L) {
        lecture?.let { lec -> TimestampStore.load(context, lec.stableId).map { ts -> ts.timeMs } }.orEmpty()
    }
    LaunchedEffect(loopStartMs, loopEndMs, position) {
        val start = loopStartMs
        val end = loopEndMs
        if (start != null && end != null && end > start + 500L && position >= end && !isSeeking) {
            player.seekTo(start)
        }
    }

    // Keep screen awake strictly while actively playing video (and release on pause/minimize/dispose).
    DisposableEffect(activity, playing, pipMode) {
        val window = activity?.window
        if (window != null && playing && !pipMode) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        onDispose {
            window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    // Restore normal playback speed if player or screen disposes during temporary 2x boost.
    DisposableEffect(player) {
        onDispose {
            if (tempBoostActive) {
                runCatching { player.setPlaybackSpeed(savedSpeedBeforeBoost) }
            }
        }
    }

    DisposableEffect(player) {
        val listener = object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) { playing = isPlaying }
            override fun onPlaybackStateChanged(state: Int) {
                duration = player.duration.takeIf { it > 0L } ?: 0L
                if (state == Player.STATE_READY) playbackError = null
            }
            override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
                playbackError = error
            }
            override fun onPlaybackParametersChanged(playbackParameters: androidx.media3.common.PlaybackParameters) {
                if (!tempBoostActive) speed = playbackParameters.speed
            }
        }
        player.addListener(listener)
        onDispose { player.removeListener(listener) }
    }

    LaunchedEffect(player, playing, loopStartMs, loopEndMs) {
        var lastSaved = System.currentTimeMillis()
        if (!isSeeking) position = player.currentPosition.coerceAtLeast(0L)
        duration = player.duration.takeIf { it > 0L } ?: 0L
        val loopActive = loopStartMs != null && loopEndMs != null && loopEndMs!! > loopStartMs!!
        val intervalMs = if (loopActive) 120L else 350L
        while (playing) {
            kotlinx.coroutines.delay(intervalMs)
            if (!isSeeking) position = player.currentPosition.coerceAtLeast(0L)
            duration = player.duration.takeIf { it > 0L } ?: 0L
            if (!isSeeking && duration > 0L && position > 0L &&
                System.currentTimeMillis() - lastSaved >= 5000L) {
                onProgress(position, duration)
                lastSaved = System.currentTimeMillis()
            }
        }
    }

    LaunchedEffect(controlsVisible, playing, isSeeking, settingsExpanded, fullscreen, touchLocked) {
        if (controlsVisible && playing && !isSeeking && !settingsExpanded && !touchLocked) {
            kotlinx.coroutines.delay(3200)
            controlsVisible = false
        }
    }

    LaunchedEffect(unlockPillVisible) {
        if (unlockPillVisible) {
            kotlinx.coroutines.delay(2400)
            unlockPillVisible = false
        }
    }

    LaunchedEffect(hudSeq) {
        if (hudMode != null) {
            kotlinx.coroutines.delay(1100)
            hudMode = null
        }
    }

    LaunchedEffect(seekSeq) {
        if (seekHudText != null) {
            kotlinx.coroutines.delay(750)
            seekHudText = null
        }
    }

    if (pipMode) {
        AndroidView(
            factory = { ctx ->
                PlayerView(ctx).apply {
                    this.player = player
                    useController = false
                    keepScreenOn = true
                    setShowBuffering(PlayerView.SHOW_BUFFERING_ALWAYS)
                }
            },
            update = {
                it.player = player
                it.keepScreenOn = playing
            },
            modifier = Modifier.fillMaxSize().background(Color.Black)
        )
        return
    }

    val videoSurface: @Composable (Modifier) -> Unit = { surfaceModifier ->
        Box(surfaceModifier.background(Color.Black)) {
            AndroidView(
                factory = { ctx ->
                    PlayerView(ctx).apply {
                        this.player = player
                        useController = false
                        keepScreenOn = playing
                        setShowBuffering(PlayerView.SHOW_BUFFERING_ALWAYS)
                        setShutterBackgroundColor(android.graphics.Color.BLACK)
                        activePlayerView = this
                    }
                },
                update = { view ->
                    view.player = player
                    view.useController = false
                    view.keepScreenOn = playing
                    activePlayerView = view
                },
                modifier = Modifier.fillMaxSize()
            )

            // Gesture layer: tap controls, double-tap seek ±10s, long-press 2× boost, vertical swipe brightness/volume.
            Box(
                Modifier
                    .fillMaxSize()
                    .pointerInput(duration, touchLocked) {
                        detectTapGestures(
                            onTap = {
                                if (touchLocked) {
                                    unlockPillVisible = !unlockPillVisible
                                } else {
                                    controlsVisible = !controlsVisible
                                    settingsExpanded = false
                                }
                            },
                            onDoubleTap = { offset ->
                                if (touchLocked) {
                                    unlockPillVisible = true
                                    return@detectTapGestures
                                }
                                val rewinding = offset.x < size.width / 2f
                                val target = if (rewinding) {
                                    (player.currentPosition - 10_000L).coerceAtLeast(0L)
                                } else {
                                    val next = player.currentPosition + 10_000L
                                    if (duration > 0L) next.coerceAtMost(duration) else next
                                }
                                player.seekTo(target)
                                seekHudText = if (rewinding) "−10s" else "+10s"
                                seekSeq++
                                MedVaultHaptics.perform(hapticView, MedVaultHaptics.Kind.LIGHT)
                                controlsVisible = true
                            },
                            onLongPress = {
                                if (touchLocked) return@detectTapGestures
                                savedSpeedBeforeBoost = speed
                                tempBoostActive = true
                                player.setPlaybackSpeed(2f)
                                MedVaultHaptics.perform(hapticView, MedVaultHaptics.Kind.MEDIUM)
                            },
                            onPress = {
                                try {
                                    awaitRelease()
                                } finally {
                                    if (tempBoostActive) {
                                        tempBoostActive = false
                                        player.setPlaybackSpeed(savedSpeedBeforeBoost)
                                    }
                                }
                            }
                        )
                    }
                    .pointerInput(touchLocked) {
                        if (touchLocked) return@pointerInput
                        var startIsLeft = true
                        var startLevel = 0.5f
                        var accumulatedDy = 0f
                        detectVerticalDragGestures(
                            onDragStart = { offset ->
                                startIsLeft = offset.x < size.width / 2f
                                accumulatedDy = 0f
                                startLevel = if (startIsLeft) {
                                    val currentAttr = activity?.window?.attributes?.screenBrightness ?: -1f
                                    if (currentAttr in 0f..1f) currentAttr else 0.55f
                                } else {
                                    val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                                    audioManager.getStreamVolume(AudioManager.STREAM_MUSIC).toFloat() / maxVol.toFloat()
                                }
                            },
                            onVerticalDrag = { change, dragAmount ->
                                change.consume()
                                accumulatedDy -= dragAmount
                                val heightPx = size.height.coerceAtLeast(240).toFloat()
                                val next = (startLevel + accumulatedDy / (heightPx * 0.8f)).coerceIn(0.02f, 1f)
                                if (startIsLeft) {
                                    activity?.window?.let { win ->
                                        val lp = win.attributes
                                        lp.screenBrightness = next
                                        win.attributes = lp
                                    }
                                    hudMode = "brightness"
                                } else {
                                    val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                                    val targetVol = (next * maxVol).toInt().coerceIn(0, maxVol)
                                    audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, targetVol, 0)
                                    hudMode = "volume"
                                }
                                hudLevel = next
                                hudSeq++
                            }
                        )
                    }
            )

            // Temporary 2x speed pill
            AnimatedVisibility(
                visible = tempBoostActive,
                enter = fadeIn(tween(120)) + scaleIn(initialScale = 0.92f),
                exit = fadeOut(tween(120)),
                modifier = Modifier.align(Alignment.TopCenter).padding(top = 18.dp)
            ) {
                Surface(
                    shape = CircleShape,
                    color = Color(0xCC111622),
                    border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.22f))
                ) {
                    Row(
                        Modifier.padding(horizontal = 14.dp, vertical = 7.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        Icon(Icons.Default.FastForward, null, tint = Color(0xFF55B8FF), modifier = Modifier.size(16.dp))
                        Text("2× Speed", color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
            }

            // Double-tap seek feedback pill
            AnimatedVisibility(
                visible = seekHudText != null,
                enter = fadeIn(tween(100)) + scaleIn(initialScale = 0.9f),
                exit = fadeOut(tween(180)),
                modifier = Modifier.align(Alignment.Center)
            ) {
                Surface(
                    shape = CircleShape,
                    color = Color(0xB80E1420),
                    border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.18f))
                ) {
                    Text(
                        seekHudText.orEmpty(),
                        Modifier.padding(horizontal = 18.dp, vertical = 8.dp),
                        color = Color.White,
                        fontSize = 14.sp,
                        fontWeight = FontWeight.Bold
                    )
                }
            }

            // Brightness / Volume Liquid Glass HUD
            AnimatedVisibility(
                visible = hudMode != null,
                enter = fadeIn(tween(110)),
                exit = fadeOut(tween(180)),
                modifier = Modifier.align(Alignment.Center)
            ) {
                Surface(
                    shape = RoundedCornerShape(18.dp),
                    color = Color(0xD8111622),
                    border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.20f))
                ) {
                    Row(
                        Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        Icon(
                            imageVector = if (hudMode == "brightness") Icons.Default.Brightness6
                            else if (hudLevel <= 0.03f) Icons.Default.VolumeOff else Icons.Default.VolumeUp,
                            contentDescription = null,
                            tint = Color.White,
                            modifier = Modifier.size(18.dp)
                        )
                        Box(
                            Modifier.width(108.dp).height(5.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.2f))
                        ) {
                            Box(
                                Modifier.fillMaxHeight().fillMaxWidth(hudLevel.coerceIn(0f, 1f)).clip(CircleShape)
                                    .background(Color(0xFF38BDF8))
                            )
                        }
                        Text("${(hudLevel * 100).toInt()}%", color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
            }

            // Pocket lock unlock pill
            AnimatedVisibility(
                visible = touchLocked && unlockPillVisible,
                enter = fadeIn(tween(140)),
                exit = fadeOut(tween(180)),
                modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 28.dp)
            ) {
                Surface(
                    shape = CircleShape,
                    color = Color(0xDC111622),
                    border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.24f)),
                    modifier = Modifier.iosPressable(scaleDown = 0.94f, hapticTick = true) {
                        touchLocked = false
                        unlockPillVisible = false
                        controlsVisible = true
                    }
                ) {
                    Row(
                        Modifier.padding(horizontal = 16.dp, vertical = 9.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(7.dp)
                    ) {
                        Icon(Icons.Default.LockOpen, null, tint = Color(0xFF55B8FF), modifier = Modifier.size(16.dp))
                        Text("Tap to unlock", color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
            }

            if (playbackError != null) {
                Card(
                    Modifier.align(Alignment.Center).padding(20.dp),
                    colors = CardDefaults.cardColors(containerColor = Color(0xF01A2233))
                ) {
                    Column(Modifier.padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text("Playback interrupted", color = Color.White, fontWeight = FontWeight.Bold)
                        Spacer(Modifier.height(6.dp))
                        Text("Check the connection and retry from your saved position.",
                            color = Color(0xFFB8C0D0), fontSize = 12.sp)
                        Spacer(Modifier.height(12.dp))
                        Button(onClick = {
                            player.seekTo(position.coerceAtLeast(0L))
                            player.prepare()
                            player.playWhenReady = true
                            playbackError = null
                        }) {
                            Icon(Icons.Default.Refresh, contentDescription = null)
                            Spacer(Modifier.width(6.dp))
                            Text("Retry")
                        }
                    }
                }
            }

            PlayerControlsVisibility(visible = controlsVisible && !touchLocked) {
                BoxWithConstraints(Modifier.fillMaxSize().then(if (fullscreen) Modifier.displayCutoutPadding() else Modifier)) {
                    val safe = if (fullscreen) 22.dp else 12.dp
                    Box(
                        Modifier.fillMaxSize().background(
                            Brush.verticalGradient(
                                0.0f to Color.Black.copy(alpha = 0.55f),
                                0.32f to Color.Transparent,
                                0.68f to Color.Transparent,
                                1.0f to Color.Black.copy(alpha = 0.55f)
                            )
                        )
                    )
                    Surface(Modifier.align(Alignment.TopStart).padding(start = safe, top = safe).size(36.dp).iosPressable(scaleDown = 0.90f, onClick = onClose),
                        shape = CircleShape, color = Color.White.copy(alpha = 0.12f), border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.16f))) {
                        Box(contentAlignment = Alignment.Center) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back to lecture list", tint = Color.White, modifier = Modifier.size(21.dp)) }
                    }
                    Row(
                        Modifier.align(Alignment.TopEnd).padding(end = safe, top = safe),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        if (lecture != null) {
                            Surface(
                                Modifier.size(36.dp).iosPressable(scaleDown = 0.90f, hapticTick = true) {
                                    val tsMs = player.currentPosition.coerceAtLeast(0L)
                                    LectureImageNotesStore.captureFromPlayerView(
                                        context = context,
                                        playerView = activePlayerView,
                                        lectureStableId = lecture.stableId,
                                        lectureTitle = lecture.title,
                                        subjectName = lecture.subjectName,
                                        timestampMs = tsMs
                                    ) { result ->
                                        result.onSuccess {
                                            captureRevision++
                                            MedVaultHaptics.perform(hapticView, MedVaultHaptics.Kind.SUCCESS)
                                            toast.show("Saved slide note at ${formatNoteTimestamp(tsMs)}", LiquidToastKind.SUCCESS)
                                        }.onFailure { err ->
                                            MedVaultHaptics.perform(hapticView, MedVaultHaptics.Kind.WARNING)
                                            toast.show(err.message ?: "Could not capture slide", LiquidToastKind.WARNING)
                                        }
                                    }
                                },
                                shape = CircleShape, color = Color.White.copy(alpha = 0.14f),
                                border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.20f))
                            ) {
                                Box(contentAlignment = Alignment.Center) {
                                    Icon(Icons.Default.PhotoCamera, "Capture slide as note", tint = Color(0xFF78AFFF), modifier = Modifier.size(18.dp))
                                }
                            }
                        }
                        if (fullscreen) {
                            Surface(
                                Modifier.size(36.dp).iosPressable(scaleDown = 0.90f, hapticTick = true) {
                                    touchLocked = true
                                    controlsVisible = false
                                    unlockPillVisible = true
                                },
                                shape = CircleShape, color = Color.White.copy(alpha = 0.12f),
                                border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.16f))
                            ) {
                                Box(contentAlignment = Alignment.Center) {
                                    Icon(Icons.Default.Lock, "Lock touch controls", tint = Color.White, modifier = Modifier.size(18.dp))
                                }
                            }
                        }
                        Surface(
                            Modifier.size(36.dp).iosPressable(scaleDown = 0.90f, onClick = onMinimize),
                            shape = CircleShape, color = Color.White.copy(alpha = 0.12f),
                            border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.16f))
                        ) {
                            Box(contentAlignment = Alignment.Center) {
                                Icon(Icons.Default.KeyboardArrowDown, "Minimize to mini-player", tint = Color.White, modifier = Modifier.size(24.dp))
                            }
                        }
                    }
                    Row(Modifier.align(Alignment.Center), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(if (fullscreen) 30.dp else 22.dp)) {
                        PlayerMinimalTransport(Icons.Default.Replay10, "Back 10 seconds", if (fullscreen) 48.dp else 42.dp) {
                            player.seekTo((player.currentPosition - 10_000L).coerceAtLeast(0L))
                            seekHudText = "−10s"; seekSeq++
                            controlsVisible = true
                        }
                        PlayerMinimalTransport(if (playing) Icons.Default.Pause else Icons.Default.PlayArrow, if (playing) "Pause" else "Play", if (fullscreen) 60.dp else 52.dp) {
                            if (player.isPlaying) player.pause() else player.play(); controlsVisible = true
                        }
                        PlayerMinimalTransport(Icons.Default.Forward10, "Forward 10 seconds", if (fullscreen) 48.dp else 42.dp) {
                            val target = player.currentPosition + 10_000L
                            player.seekTo(if (duration > 0L) target.coerceAtMost(duration) else target)
                            seekHudText = "+10s"; seekSeq++
                            controlsVisible = true
                        }
                    }
                    Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth().padding(start = safe, end = safe, bottom = if (fullscreen) safe else 7.dp)) {
                        PlayerTimeline(
                            position = position,
                            duration = duration,
                            onSeekChange = { isSeeking = true; position = it },
                            onSeekFinished = {
                                val seeked = it.coerceIn(0L, duration.coerceAtLeast(0L))
                                player.seekTo(seeked)
                                position = seeked
                                isSeeking = false
                                if (duration > 0L) onProgress(seeked, duration)
                                MedVaultHaptics.perform(hapticView, MedVaultHaptics.Kind.LIGHT)
                            },
                            modifier = Modifier.fillMaxWidth().height(25.dp),
                            timestampMarkersMs = timestampMarkersMs
                        )
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text("${formatTime(position)} / ${formatTime(duration)}", color = Color.White.copy(alpha = 0.94f), fontSize = 11.sp, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f))
                            if (loopStartMs != null) {
                                Surface(
                                    modifier = Modifier.height(26.dp).iosPressable(scaleDown = 0.92f, hapticTick = true) {
                                        loopStartMs = null; loopEndMs = null
                                    },
                                    shape = CircleShape,
                                    color = Color(0xFF38BDF8).copy(alpha = 0.25f),
                                    border = androidx.compose.foundation.BorderStroke(1.dp, Color(0xFF38BDF8).copy(alpha = 0.6f))
                                ) {
                                    Box(Modifier.padding(horizontal = 8.dp), contentAlignment = Alignment.Center) {
                                        Text(
                                            if (loopEndMs != null) "A–B Loop ✕" else "A: ${formatTime(loopStartMs!!)}",
                                            color = Color(0xFF9BE7FF),
                                            fontSize = 10.sp,
                                            fontWeight = FontWeight.SemiBold
                                        )
                                    }
                                }
                            }
                            if (fullscreen && lecture != null) {
                                LiquidBookmarkButton(
                                    contentId = "video:" + lecture.stableId,
                                    title = lecture.title,
                                    contentType = "video",
                                    sourceEdition = activeEdition,
                                    workspaceStyle = true
                                )
                            }
                            Surface(Modifier.height(29.dp).iosPressable(scaleDown = 0.94f) { settingsExpanded = !settingsExpanded }, shape = RoundedCornerShape(9.dp), color = Color.White.copy(alpha = 0.12f), border = androidx.compose.foundation.BorderStroke(1.dp, Color.White.copy(alpha = 0.12f))) {
                                Box(Modifier.padding(horizontal = 9.dp), contentAlignment = Alignment.Center) { Text(String.format(java.util.Locale.US, "%.2gx", speed), color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.SemiBold) }
                            }
                            Box(Modifier.size(34.dp).iosPressable(scaleDown = 0.90f, onClick = onPip), contentAlignment = Alignment.Center) { Icon(Icons.Default.PictureInPictureAlt, "Picture in picture", tint = Color.White, modifier = Modifier.size(18.dp)) }
                            Box(Modifier.size(34.dp).iosPressable(scaleDown = 0.90f, onClick = onFullscreen), contentAlignment = Alignment.Center) { Icon(if (fullscreen) Icons.Default.FullscreenExit else Icons.Default.Fullscreen, if (fullscreen) "Exit fullscreen" else "Fullscreen", tint = Color.White, modifier = Modifier.size(19.dp)) }
                        }
                    }
                    if (settingsExpanded) Column(
                        Modifier.align(Alignment.BottomEnd)
                            .padding(end = safe, bottom = if (fullscreen) 82.dp else 66.dp)
                            .width(172.dp)
                            .clip(RoundedCornerShape(14.dp))
                            .background(Color(0xF5171D2A))
                            .border(1.dp, Color.White.copy(alpha = 0.14f), RoundedCornerShape(14.dp))
                            .padding(6.dp)
                    ) {
                        Row(
                            Modifier.fillMaxWidth().height(32.dp).clip(RoundedCornerShape(8.dp))
                                .background(if (skipSilence) Color(0xFF38BDF8).copy(alpha = 0.16f) else Color.Transparent)
                                .iosPressable(scaleDown = 0.96f, hapticTick = true) {
                                    skipSilence = !skipSilence
                                    player.skipSilenceEnabled = skipSilence
                                }.padding(horizontal = 9.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text("Skip silence", color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                            Spacer(Modifier.weight(1f))
                            if (skipSilence) Icon(Icons.Default.Check, null, tint = Color(0xFF38BDF8), modifier = Modifier.size(14.dp))
                        }
                        Row(
                            Modifier.fillMaxWidth().height(32.dp).clip(RoundedCornerShape(8.dp))
                                .background(if (loopStartMs != null) Color(0xFF38BDF8).copy(alpha = 0.16f) else Color.Transparent)
                                .iosPressable(scaleDown = 0.96f, hapticTick = true) {
                                    when {
                                        loopStartMs == null -> loopStartMs = player.currentPosition.coerceAtLeast(0L)
                                        loopEndMs == null -> {
                                            val cur = player.currentPosition.coerceAtLeast(0L)
                                            if (cur > loopStartMs!! + 500L) loopEndMs = cur
                                            else { loopStartMs = null; loopEndMs = null }
                                        }
                                        else -> { loopStartMs = null; loopEndMs = null }
                                    }
                                    settingsExpanded = false
                                }.padding(horizontal = 9.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Text(
                                when {
                                    loopStartMs == null -> "A–B Loop: Set A"
                                    loopEndMs == null -> "A–B Loop: Set B"
                                    else -> "Clear A–B Loop"
                                },
                                color = Color.White,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Medium
                            )
                        }
                        HorizontalDivider(Modifier.padding(vertical = 4.dp), color = Color.White.copy(alpha = 0.10f))
                        listOf(0.5f, 0.75f, 1f, 1.25f, 1.5f, 1.75f, 2f, 2.5f, 3f).forEach { rate ->
                            Row(Modifier.fillMaxWidth().height(28.dp).clip(RoundedCornerShape(8.dp)).background(if (kotlin.math.abs(speed - rate) < 0.01f) Color.White.copy(alpha = 0.10f) else Color.Transparent).iosPressable(scaleDown = 0.96f, hapticTick = true) { speed = rate; player.setPlaybackSpeed(rate); settingsExpanded = false }.padding(horizontal = 9.dp), verticalAlignment = Alignment.CenterVertically) {
                                Text(String.format(java.util.Locale.US, "%.2gx", rate), color = Color.White, fontSize = 12.sp); Spacer(Modifier.weight(1f)); if (kotlin.math.abs(speed - rate) < 0.01f) Icon(Icons.Default.Check, null, tint = Color(0xFF8EBBFF), modifier = Modifier.size(14.dp))
                            }
                        }
                    }
                }
            }
        }
    }

    val openPdfSmart: (File, String) -> Unit = { pdfFile, pdfTitle ->
        if (isTabletDevice && !fullscreen) {
            splitPdfPair = pdfFile to pdfTitle
        } else {
            onOpenPdf(pdfFile, pdfTitle)
        }
    }

    if (isTabletLandscape) {
        Row(Modifier.fillMaxSize().background(AppBg)) {
            Column(
                Modifier.weight(if (splitPdfPair != null) 0.54f else 0.62f).fillMaxHeight().background(Color.Black),
                verticalArrangement = Arrangement.Center
            ) {
                videoSurface(Modifier.fillMaxWidth().aspectRatio(16f / 9f))
            }
            Box(Modifier.width(1.dp).fillMaxHeight().background(Color.White.copy(alpha = 0.08f)))
            Column(Modifier.weight(if (splitPdfPair != null) 0.46f else 0.38f).fillMaxHeight()) {
                val activeSplit = splitPdfPair
                if (activeSplit != null && activeSplit.first.isFile) {
                    EmbeddedPdfStudyPane(
                        file = activeSplit.first,
                        title = activeSplit.second,
                        onClose = { splitPdfPair = null },
                        onOpenFull = { f, t -> splitPdfPair = null; onOpenPdf(f, t) },
                        modifier = Modifier.fillMaxSize()
                    )
                } else if (lecture != null) {
                    TelegramLectureWorkspace(
                        lecture = lecture,
                        player = player,
                        scrollState = workspaceScroll,
                        onSelectLecture = onSelectLecture,
                        watchRecords = watchRecords,
                        activeEdition = activeEdition,
                        onDownloadLecture = onDownloadLecture,
                        activeDownloads = activeDownloads,
                        downloadedLectures = downloadedLectures,
                        onMarkComplete = onMarkComplete,
                        onOpenPdf = openPdfSmart,
                        captureRevision = captureRevision
                    )
                }
            }
        }
    } else if (isTabletPortrait) {
        Column(
            Modifier.fillMaxSize().background(AppBg)
        ) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .background(Color.Black),
                contentAlignment = Alignment.Center
            ) {
                videoSurface(
                    Modifier
                        .widthIn(max = 720.dp)
                        .fillMaxWidth()
                        .aspectRatio(16f / 9f)
                )
            }
            val activeSplit = splitPdfPair
            if (activeSplit != null && activeSplit.first.isFile) {
                EmbeddedPdfStudyPane(
                    file = activeSplit.first,
                    title = activeSplit.second,
                    onClose = { splitPdfPair = null },
                    onOpenFull = { f, t -> splitPdfPair = null; onOpenPdf(f, t) },
                    modifier = Modifier.weight(1f).fillMaxWidth()
                )
            } else {
                TelegramLectureWorkspace(
                    lecture = lecture,
                    player = player,
                    scrollState = workspaceScroll,
                    onSelectLecture = onSelectLecture,
                    watchRecords = watchRecords,
                    activeEdition = activeEdition,
                    onDownloadLecture = onDownloadLecture,
                    activeDownloads = activeDownloads,
                    downloadedLectures = downloadedLectures,
                    onMarkComplete = onMarkComplete,
                    onOpenPdf = openPdfSmart
                )
            }
        }
    } else {
        Column(
            Modifier.fillMaxSize().background(if (fullscreen) Color.Black else AppBg)
        ) {
            videoSurface(
                Modifier
                    .fillMaxWidth()
                    .then(if (fullscreen) Modifier.weight(1f) else Modifier.aspectRatio(16f / 9f))
            )
            if (!fullscreen && lecture != null) {
                TelegramLectureWorkspace(
                    lecture = lecture,
                    player = player,
                    scrollState = workspaceScroll,
                    onSelectLecture = onSelectLecture,
                    watchRecords = watchRecords,
                    activeEdition = activeEdition,
                    onDownloadLecture = onDownloadLecture,
                    activeDownloads = activeDownloads,
                    downloadedLectures = downloadedLectures,
                    onMarkComplete = onMarkComplete,
                    onOpenPdf = onOpenPdf
                )
            }
        }
    }
}

@Composable
private fun PlayerMinimalTransport(icon: androidx.compose.ui.graphics.vector.ImageVector, description: String, size: androidx.compose.ui.unit.Dp, onClick: () -> Unit) {
    Surface(Modifier.size(size).iosPressable(scaleDown = 0.90f, onClick = onClick),shape=CircleShape,color=Color.Black.copy(alpha=0.28f),border=androidx.compose.foundation.BorderStroke(1.dp,Color.White.copy(alpha=0.10f))) {
        Box(contentAlignment=Alignment.Center) {
            AnimatedContent(
                targetState = icon,
                transitionSpec = { fadeIn(tween(110)) togetherWith fadeOut(tween(90)) },
                label = "player_transport_icon"
            ) { animatedIcon ->
                Icon(animatedIcon,description,tint=Color.White,modifier=Modifier.size(if(size>50.dp)29.dp else 24.dp))
            }
        }
    }
}

@Composable
private fun PlayerTimeline(
    position: Long,
    duration: Long,
    onSeekChange: (Long) -> Unit,
    onSeekFinished: (Long) -> Unit,
    modifier: Modifier = Modifier,
    timestampMarkersMs: List<Long> = emptyList()
) {
    var dragging by remember { mutableStateOf(false) }
    var dragPosition by remember { mutableLongStateOf(position) }
    val animatedTrackHeight by animateFloatAsState(
        targetValue = if (dragging) 8f else 4f,
        animationSpec = MedVaultMotion.SnappySpring,
        label = "player_timeline_track"
    )
    val animatedThumbRadius by animateFloatAsState(
        targetValue = if (dragging) 5.5f else 3f,
        animationSpec = MedVaultMotion.SnappySpring,
        label = "player_timeline_thumb"
    )
    val currentDuration = duration.coerceAtLeast(1L)

    Canvas(
        modifier = modifier.height(28.dp)
            .pointerInput(currentDuration) {
                detectTapGestures { offset ->
                    val fraction = (offset.x / size.width).coerceIn(0f, 1f)
                    val target = (fraction * currentDuration).toLong()
                    onSeekChange(target)
                    onSeekFinished(target)
                }
            }
            .pointerInput(currentDuration) {
                detectDragGestures(
                    onDragStart = { offset ->
                        dragging = true
                        val fraction = (offset.x / size.width).coerceIn(0f, 1f)
                        dragPosition = (fraction * currentDuration).toLong()
                        onSeekChange(dragPosition)
                    },
                    onDragEnd = {
                        dragging = false
                        onSeekFinished(dragPosition)
                    },
                    onDragCancel = {
                        dragging = false
                        onSeekFinished(dragPosition)
                    },
                    onDrag = { change, _ ->
                        change.consume()
                        val fraction = (change.position.x / size.width).coerceIn(0f, 1f)
                        dragPosition = (fraction * currentDuration).toLong()
                        onSeekChange(dragPosition)
                    }
                )
            }
    ) {
        val fraction = (if (dragging) dragPosition else position).toFloat()
            .div(currentDuration.toFloat()).coerceIn(0f, 1f)
        val trackHeight = animatedTrackHeight.dp.toPx()
        val top = (size.height - trackHeight) / 2f
        val radius = CornerRadius(trackHeight / 2f, trackHeight / 2f)
        val progressWidth = size.width * fraction

        // Dark glass rail remains visible over white lecture slides; a subtle
        // light rim keeps it defined over dark footage.
        drawRoundRect(
            color = Color.Black.copy(alpha = 0.48f),
            topLeft = Offset(0f, top - 1.dp.toPx()),
            size = androidx.compose.ui.geometry.Size(size.width, trackHeight + 2.dp.toPx()),
            cornerRadius = CornerRadius((trackHeight + 2.dp.toPx()) / 2f)
        )
        drawRoundRect(
            color = Color.White.copy(alpha = 0.34f),
            topLeft = Offset(0f, top),
            size = androidx.compose.ui.geometry.Size(size.width, trackHeight),
            cornerRadius = radius
        )
        drawRoundRect(
            color = Color.White.copy(alpha = 0.16f),
            topLeft = Offset(0f, top),
            size = androidx.compose.ui.geometry.Size(size.width, 1.dp.toPx()),
            cornerRadius = CornerRadius(1.dp.toPx())
        )
        if (duration > 0L && timestampMarkersMs.isNotEmpty()) {
            timestampMarkersMs.forEach { markerMs ->
                val markerFraction = (markerMs.toFloat() / currentDuration.toFloat()).coerceIn(0f, 1f)
                val x = size.width * markerFraction
                drawCircle(
                    color = Color(0xFFFFD580),
                    radius = 2.6.dp.toPx(),
                    center = Offset(x, size.height / 2f)
                )
            }
        }
        if (progressWidth > 0f) {
            drawRoundRect(
                color = Color.Black.copy(alpha = 0.22f),
                topLeft = Offset(0f, top - 1.dp.toPx()),
                size = androidx.compose.ui.geometry.Size(progressWidth, trackHeight + 2.dp.toPx()),
                cornerRadius = CornerRadius((trackHeight + 2.dp.toPx()) / 2f)
            )
            drawRoundRect(
                color = Color(0xFF38BDF8),
                topLeft = Offset(0f, top),
                size = androidx.compose.ui.geometry.Size(progressWidth, trackHeight),
                cornerRadius = radius
            )
            drawCircle(
                color = Color.Black.copy(alpha = 0.28f),
                radius = animatedThumbRadius.dp.toPx(),
                center = Offset(progressWidth.coerceIn(0f, size.width), size.height / 2f)
            )
            drawCircle(
                color = Color(0xFF38BDF8),
                radius = (animatedThumbRadius - 0.5f).dp.toPx(),
                center = Offset(progressWidth.coerceIn(0f, size.width), size.height / 2f)
            )
        }
    }
}

@Composable
private fun PlayerVolumeSlider(
    value: Float,
    onValueChange: (Float) -> Unit,
    modifier: Modifier = Modifier
) {
    Canvas(
        modifier = modifier.height(24.dp)
            .pointerInput(Unit) {
                detectTapGestures { offset ->
                    onValueChange((offset.x / size.width).coerceIn(0f, 1f))
                }
            }
            .pointerInput(Unit) {
                detectDragGestures { change, _ ->
                    change.consume()
                    onValueChange((change.position.x / size.width).coerceIn(0f, 1f))
                }
            }
    ) {
        val fraction = value.coerceIn(0f, 1f)
        val trackHeight = 4.dp.toPx()
        val top = (size.height - trackHeight) / 2f
        val radius = CornerRadius(trackHeight / 2f)
        drawRoundRect(
            color = Color.White.copy(alpha = 0.36f),
            topLeft = Offset(0f, top),
            size = androidx.compose.ui.geometry.Size(size.width, trackHeight),
            cornerRadius = radius
        )
        if (fraction > 0f) {
            val progressWidth = size.width * fraction
            drawRoundRect(
                color = Color.White,
                topLeft = Offset(0f, top),
                size = androidx.compose.ui.geometry.Size(progressWidth, trackHeight),
                cornerRadius = radius
            )
            drawCircle(
                color = Color.White,
                radius = 4.dp.toPx(),
                center = Offset(progressWidth.coerceIn(0f, size.width), size.height / 2f)
            )
        }
    }
}

@Composable
private fun PlayerGlassCircleButton(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    description: String,
    diameter: androidx.compose.ui.unit.Dp,
    iconSize: androidx.compose.ui.unit.Dp,
    stronger: Boolean = false,
    onClick: () -> Unit
) {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = if (pressed) 0.92f else 1f,
        animationSpec = spring(dampingRatio = 0.52f, stiffness = 720f),
        label = "glassButtonScale"
    )
    val hapticView = LocalView.current
    val fill = if (stronger) {
        Brush.verticalGradient(listOf(Color(0x7AFFFFFF), Color(0x50313B4B), Color(0xA51A2233)))
    } else {
        Brush.verticalGradient(listOf(Color(0x60FFFFFF), Color(0x3D252D3B), Color(0xA51A2233)))
    }

    Box(
        Modifier.size(diameter)
             .clip(CircleShape)
            .background(fill, CircleShape)
            .border(1.dp, Brush.verticalGradient(
                listOf(Color(0xAFFFFFFF), Color(0x44FFFFFF), Color(0x22FFFFFF))
            ), CircleShape)
            .iosPressable(scaleDown = 0.94f, onClick = onClick),
        contentAlignment = Alignment.Center
    ) {
        Icon(icon, contentDescription = description, tint = Color.White, modifier = Modifier.size(iconSize))
    }
}

@Composable
private fun PlayerControlsVisibility(
    visible: Boolean,
    content: @Composable () -> Unit
) {
    AnimatedVisibility(
        visible = visible,
        enter = fadeIn(animationSpec = tween(150)) +
            scaleIn(initialScale = 0.985f, animationSpec = MedVaultMotion.FluidSpring),
        exit = fadeOut(animationSpec = tween(260)),
        modifier = Modifier.fillMaxSize()
    ) {
        content()
    }
}

@Composable
private fun PlayerGlassCapsule(
    modifier: Modifier = Modifier,
    stronger: Boolean = false,
    content: @Composable RowScope.() -> Unit
) {
    val shape = RoundedCornerShape(50)
    val surfaceBrush = if (stronger) {
        Brush.verticalGradient(listOf(Color(0x72FFFFFF), Color(0x66232B3A), Color(0xA51A2233)))
    } else {
        Brush.verticalGradient(listOf(Color(0x58FFFFFF), Color(0x49232B3A), Color(0x98151D2B)))
    }
    Row(
        modifier
            .graphicsLayer {
                shadowElevation = 16.dp.toPx()
                this.shape = shape
                clip = true
            }
            .background(surfaceBrush, shape)
            .border(1.dp, Brush.verticalGradient(
                listOf(Color(0x99FFFFFF), Color(0x42FFFFFF), Color(0x20FFFFFF))
            ), shape)
            .padding(horizontal = 5.dp, vertical = 3.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center,
        content = content
    )
}

@Composable
private fun PlayerGlassAction(
    label: String,
    onClick: () -> Unit
) {
    val shape = RoundedCornerShape(50)
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = if (pressed) 0.92f else 1f,
        animationSpec = spring(dampingRatio = 0.52f, stiffness = 720f),
        label = "glassPillScale"
    )
    val hapticView = LocalView.current
    Row(
        Modifier
            .clip(shape)
            .background(Brush.verticalGradient(listOf(Color(0x66FFFFFF), Color(0x421B2433), Color(0x88151D2B))))
            .border(1.dp, Brush.verticalGradient(listOf(Color(0x88FFFFFF), Color(0x33FFFFFF))), shape)
             .iosPressable(scaleDown = 0.94f, onClick = onClick)
            .height(34.dp)
            .padding(horizontal = 10.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(label, color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Medium)
    }
}

@Composable
private fun PlayerGlassIconAction(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    description: String,
    onClick: () -> Unit
) {
    val shape = RoundedCornerShape(50)
    Box(
        Modifier
            .size(42.dp)
            .clip(shape)
            .background(
                Brush.verticalGradient(listOf(Color(0x66FFFFFF), Color(0x421B2433), Color(0x88151D2B))),
                shape
            )
            .border(1.dp, Color(0x55FFFFFF), shape)
            .iosPressable(scaleDown = 0.94f, onClick = onClick),
        contentAlignment = Alignment.Center
    ) {
        Icon(icon, contentDescription = description, tint = Color.White, modifier = Modifier.size(20.dp))
    }
}

@Composable
private fun GlassPlayerButton(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    description: String,
    onClick: () -> Unit
) {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val scale by animateFloatAsState(
        targetValue = if (pressed) 0.92f else 1f,
        animationSpec = spring(dampingRatio = 0.52f, stiffness = 720f),
        label = "glassIconScale"
    )
    val hapticView = LocalView.current
    IconButton(
        onClick = {
            MedVaultHaptics.perform(hapticView, MedVaultHaptics.Kind.LIGHT)
            onClick()
        },
        interactionSource = interaction,
        modifier = Modifier.size(34.dp).graphicsLayer { scaleX = scale; scaleY = scale }
    ) {
        Icon(icon, contentDescription = description, tint = Color.White, modifier = Modifier.size(19.dp))
    }
}

// =============================================================
// HELPERS
// =============================================================

private fun formatTime(ms: Long): String = formatDurationSeconds(ms.coerceAtLeast(0L) / 1000L)

internal fun formatDurationSeconds(totalSeconds: Long): String {
    val safe = totalSeconds.coerceAtLeast(0L)
    val hours = safe / 3600L
    val minutes = (safe % 3600L) / 60L
    val seconds = safe % 60L
    return if (hours > 0L) "%d:%02d:%02d".format(hours, minutes, seconds)
    else "%02d:%02d".format(minutes, seconds)
}


@Composable
private fun MedVaultBrandSplash() {
    val context = LocalContext.current
    val reducedMotion = rememberReducedMotion()
    val mark = remember(context) {
        BitmapFactory.decodeResource(context.resources, R.drawable.medvault_emblem_freeform).asImageBitmap()
    }
    val iconReveal = remember { Animatable(if (reducedMotion) 1f else 0f) }
    val contentReveal = remember { Animatable(if (reducedMotion) 1f else 0f) }
    val ambient = rememberInfiniteTransition(label = "medvault-premium-ambient")
    val ambientPulse by ambient.animateFloat(
        initialValue = 0.92f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(2200, easing = androidx.compose.animation.core.FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse
        ),
        label = "ambient-pulse"
    )
    val logo = iconReveal.value
    val content = contentReveal.value

    LaunchedEffect(reducedMotion) {
        if (reducedMotion) {
            iconReveal.snapTo(1f)
            contentReveal.snapTo(1f)
        } else {
            iconReveal.animateTo(
                1f,
                animationSpec = androidx.compose.animation.core.spring(
                    dampingRatio = 0.80f,
                    stiffness = 220f
                )
            )
            kotlinx.coroutines.delay(60)
            contentReveal.animateTo(
                1f,
                animationSpec = tween(
                    durationMillis = 480,
                    easing = androidx.compose.animation.core.FastOutSlowInEasing
                )
            )
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(
                Brush.verticalGradient(
                    colorStops = arrayOf(
                        0f to Color(0xFF020611),
                        0.34f to Color(0xFF07172D),
                        0.68f to Color(0xFF061329),
                        1f to Color(0xFF02050D)
                    )
                )
            ),
        contentAlignment = Alignment.Center
    ) {
        // A single restrained halo ties the emblem into the background.
        Canvas(Modifier.fillMaxSize()) {
            val glowCenter = Offset(size.width * 0.5f, size.height * 0.405f)
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(
                        Color(0xFF1C69B5).copy(alpha = 0.16f * ambientPulse),
                        Color(0xFF0A2A50).copy(alpha = 0.07f * ambientPulse),
                        Color.Transparent
                    ),
                    center = glowCenter,
                    radius = size.width * 0.68f
                ),
                radius = size.width * 0.68f,
                center = glowCenter
            )
        }

        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 26.dp)
        ) {
            // The emblem is presented directly on the background, not inside another app-icon tile.
            Box(
                modifier = Modifier
                    .size(184.dp)
                    .graphicsLayer {
                        alpha = logo
                        val scale = 0.94f + 0.06f * logo
                        scaleX = scale
                        scaleY = scale
                        translationY = (1f - logo) * 14.dp.toPx()
                    },
                contentAlignment = Alignment.Center
            ) {
                Box(
                    Modifier
                        .size(172.dp)
                        .background(
                            Brush.radialGradient(
                                listOf(
                                    Color(0x443D9FFF).copy(alpha = ambientPulse),
                                    Color(0x18236BC0).copy(alpha = ambientPulse),
                                    Color.Transparent
                                )
                            ),
                            CircleShape
                        )
                )
                Image(
                    bitmap = mark,
                    contentDescription = "MedVault emblem",
                    contentScale = ContentScale.Fit,
                    modifier = Modifier.size(width = 166.dp, height = 182.dp)
                )
            }

            Spacer(Modifier.height(30.dp))
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.graphicsLayer {
                    alpha = content
                    translationY = (1f - content) * 12.dp.toPx()
                }
            ) {
                Text(
                    "Med",
                    color = Color(0xFFF5F8FF),
                    fontSize = 42.sp,
                    fontWeight = FontWeight.SemiBold,
                    letterSpacing = (-2.0).sp
                )
                Text(
                    "Vault",
                    color = Color(0xFF69BEFF),
                    fontSize = 42.sp,
                    fontWeight = FontWeight.SemiBold,
                    letterSpacing = (-2.0).sp
                )
            }

            Spacer(Modifier.height(9.dp))
            Text(
                "YOUR MEDICAL LEARNING LIBRARY",
                color = Color(0xFFC7D9EE).copy(alpha = content * 0.88f),
                fontSize = 9.sp,
                letterSpacing = 2.45.sp
            )

            Spacer(Modifier.height(48.dp))
            Box(
                Modifier
                    .width(116.dp)
                    .height(2.dp)
                    .clip(CircleShape)
                    .background(Color(0xFF17385B))
                    .graphicsLayer { alpha = content }
            ) {
                Box(
                    Modifier
                        .fillMaxWidth(content)
                        .fillMaxHeight()
                        .clip(CircleShape)
                        .background(
                            Brush.horizontalGradient(
                                listOf(
                                    Color(0xFF238FFF),
                                    Color(0xFFDDF6FF),
                                    Color(0xFF55B8FF)
                                )
                            )
                        )
                )
            }

            Spacer(Modifier.height(30.dp))
            Text(
                "Made with ❤️ by Aftab",
                color = Color(0xFFE7F1FF).copy(alpha = content),
                fontSize = 12.sp,
                fontWeight = FontWeight.Medium,
                letterSpacing = 0.15.sp,
                modifier = Modifier.graphicsLayer {
                    alpha = content
                    translationY = (1f - content) * 7.dp.toPx()
                }
            )
        }
    }
}


class MedVaultLaunchFlowViewModel : ViewModel() {
    var phase by mutableStateOf("greeting")
    var displayName by mutableStateOf("")
    private var initialized = false

    fun initialize(prefs: android.content.SharedPreferences, hasExistingAccount: Boolean = false) {
        if (initialized) return
        initialized = true
        val savedName = prefs.getString("display_name", null)?.trim().orEmpty()
        val completed = prefs.getBoolean("has_completed_onboarding", false) ||
            prefs.getBoolean("onboarding_complete", false) || savedName.isNotBlank() || hasExistingAccount
        if (completed) {
            // Commit synchronously before the first route is selected, so process death
            // cannot send an established user back through onboarding.
            prefs.edit().putBoolean("has_completed_onboarding", true)
                .putBoolean("onboarding_complete", true).commit()
        }
        displayName = savedName
        phase = if (completed) "home" else "welcome"
    }

    fun saveProfile(prefs: android.content.SharedPreferences, name: String) {
        val cleanName = name.trim()
        if (cleanName.isBlank()) return
        prefs.edit().putString("display_name", cleanName)
            .putBoolean("has_completed_onboarding", true)
            .putBoolean("onboarding_complete", true).commit()
        displayName = cleanName
        phase = "home"
    }
}

@Composable
private fun MedVaultLaunchFlowScreen(
    phase: String,
    displayName: String,
    onWelcomeFinished: () -> Unit,
    onProfileSaved: (String) -> Unit,
    onGreetingFinished: () -> Unit
) {
    when (phase) {
        "welcome" -> MedVaultNamasteWelcomeScreen(onContinue = onWelcomeFinished)
        "profile" -> MedVaultProfileSetupScreen(onSave = onProfileSaved)
        "greeting" -> MedVaultAmbientGreetingScreen(displayName, onGreetingFinished)
    }
}

@Composable
private fun MedVaultNamasteWelcomeScreen(onContinue: () -> Unit) {
    val greetings = remember { listOf("Hello", "नमस्ते", "નમસ્તે", "வணக்கம்", "নমস্কার", "ਸਤ ਸ੍ਰੀ ਅਕਾਲ") }
    var index by remember { mutableIntStateOf(0) }
    LaunchedEffect(Unit) {
        while (true) {
            kotlinx.coroutines.delay(620)
            index = (index + 1) % greetings.size
        }
    }
    Box(Modifier.fillMaxSize().background(Color(0xFF050914)), contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            val center = Offset(size.width * 0.5f, size.height * 0.43f)
            drawCircle(Brush.radialGradient(listOf(Color(0xFF315DCE).copy(alpha = 0.20f), Color.Transparent), center, size.width * 0.78f), size.width * 0.78f, center)
        }
        Column(Modifier.fillMaxWidth().padding(horizontal = 28.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            AnimatedContent(
                targetState = greetings[index],
                transitionSpec = {
                    (fadeIn(tween(360)) + androidx.compose.animation.slideInVertically(tween(360)) { it / 7 }) togetherWith
                        (fadeOut(tween(220)) + androidx.compose.animation.slideOutVertically(tween(220)) { -it / 9 })
                },
                label = "namaste-language-cycle"
            ) { greeting ->
                Text(greeting, color = Color(0xFFF5F7FF), fontSize = if (greeting == "ਸਤ ਸ੍ਰੀ ਅਕਾਲ") 34.sp else 42.sp, fontWeight = FontWeight.Medium, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
            }
            Spacer(Modifier.height(34.dp))
            Spacer(Modifier.height(34.dp))
            TextButton(onClick = onContinue) { Text("Set up profile", color = Color(0xFF8FB8FF), fontSize = 14.sp) }
        }
    }
}

@Composable
private fun MedVaultProfileSetupScreen(onSave: (String) -> Unit) {
    var name by remember { mutableStateOf("") }
    val canContinue = name.trim().isNotEmpty()
    Box(
        Modifier.fillMaxSize().background(Color(0xFF050914)).imePadding(),
        contentAlignment = Alignment.Center
    ) {
        Canvas(Modifier.fillMaxSize()) {
            val center = Offset(size.width * 0.5f, size.height * 0.30f)
            drawCircle(
                Brush.radialGradient(
                    listOf(Color(0xFF234B9C).copy(alpha = 0.19f), Color.Transparent),
                    center, size.width * 0.66f
                ),
                size.width * 0.66f, center
            )
        }
        Column(
            Modifier.fillMaxWidth()
                .verticalScroll(androidx.compose.foundation.rememberScrollState())
                .padding(horizontal = 28.dp, vertical = 28.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center
        ) {
            Text(
                "What shall we call you, doc?",
                color = Color.White,
                fontSize = 27.sp,
                fontWeight = FontWeight.SemiBold,
                textAlign = androidx.compose.ui.text.style.TextAlign.Center
            )
            Spacer(Modifier.height(34.dp))
            OutlinedTextField(
                value = name,
                onValueChange = { name = it },
                modifier = Modifier.fillMaxWidth(),
                singleLine = true,
                placeholder = { Text("Your name", color = Color(0xFF77839B)) },
                shape = RoundedCornerShape(18.dp),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedBorderColor = Color(0xFF78AFFF),
                    unfocusedBorderColor = Color(0xFF34415A),
                    focusedTextColor = Color.White,
                    unfocusedTextColor = Color.White,
                    cursorColor = Color(0xFF78AFFF)
                ),
                keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(
                    capitalization = androidx.compose.ui.text.input.KeyboardCapitalization.Words,
                    imeAction = androidx.compose.ui.text.input.ImeAction.Done
                )
            )
            Spacer(Modifier.height(24.dp))
            Button(
                onClick = { if (canContinue) onSave(name) },
                enabled = canContinue,
                modifier = Modifier.fillMaxWidth().height(54.dp),
                shape = RoundedCornerShape(18.dp),
                colors = ButtonDefaults.buttonColors(
                    containerColor = Color(0xFF78AFFF),
                    contentColor = Color(0xFF071326),
                    disabledContainerColor = Color(0xFF33415B),
                    disabledContentColor = Color(0xFF7E8AA2)
                )
            ) {
                Text("Continue", fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

@Composable
private fun MedVaultAmbientGreetingScreen(displayName: String, onFinished: () -> Unit) {
    val greeting = remember {
        when (java.time.LocalTime.now().hour) {
            in 5..11 -> "Good morning"
            in 12..16 -> "Good afternoon"
            in 17..20 -> "Good evening"
            else -> "Hello"
        }
    }
    val cleanName = displayName.ifBlank { "there" }
    var showGreeting by remember { mutableStateOf(false) }
    var showName by remember { mutableStateOf(false) }
    var showPrompt by remember { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        showGreeting = true
        kotlinx.coroutines.delay(220)
        showName = true
        kotlinx.coroutines.delay(180)
        showPrompt = true
        kotlinx.coroutines.delay(1450)
        onFinished()
    }

    Box(
        Modifier.fillMaxSize().background(Color(0xFF050914)),
        contentAlignment = Alignment.CenterStart
    ) {
        Canvas(Modifier.fillMaxSize()) {
            val upperGlow = Offset(size.width * 0.82f, size.height * 0.12f)
            drawCircle(
                Brush.radialGradient(
                    listOf(Color(0xFF385EC8).copy(alpha = 0.105f), Color(0xFF1B3478).copy(alpha = 0.035f), Color.Transparent),
                    upperGlow, size.width * 0.82f
                ),
                size.width * 0.82f, upperGlow
            )
            val lowerGlow = Offset(size.width * 0.04f, size.height * 0.82f)
            drawCircle(
                Brush.radialGradient(
                    listOf(Color(0xFF294A9D).copy(alpha = 0.075f), Color.Transparent),
                    lowerGlow, size.width * 0.58f
                ),
                size.width * 0.58f, lowerGlow
            )
        }

        Column(
            Modifier.fillMaxWidth()
                .padding(horizontal = 30.dp)
                .offset(y = (-24).dp),
            horizontalAlignment = Alignment.Start
        ) {
            androidx.compose.animation.AnimatedVisibility(
                visible = showGreeting,
                enter = fadeIn(tween(360)) +
                    androidx.compose.animation.slideInVertically(tween(360)) { it / 14 },
                exit = ExitTransition.None
            ) {
                Text(greeting, color = Color(0xFFB9C9F7), fontSize = 32.sp, fontWeight = FontWeight.Normal)
            }
            androidx.compose.animation.AnimatedVisibility(
                visible = showName,
                enter = fadeIn(tween(420)) +
                    androidx.compose.animation.slideInVertically(tween(420)) { it / 10 },
                exit = ExitTransition.None
            ) {
                Text(cleanName, color = Color.White, fontSize = 60.sp, fontWeight = FontWeight.SemiBold,
                    letterSpacing = (-1.2).sp)
            }
            Spacer(Modifier.height(8.dp))
            androidx.compose.animation.AnimatedVisibility(
                visible = showPrompt,
                enter = fadeIn(tween(380)),
                exit = ExitTransition.None
            ) {
                Text("Ready for today's learning?", color = Color(0xFF9AA4B8), fontSize = 17.sp,
                    fontWeight = FontWeight.Normal)
            }
        }
    }
}

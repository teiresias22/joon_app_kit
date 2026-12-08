package dev.joon.joon_restore_credentials

import android.content.Context
import android.os.Build
import androidx.credentials.ClearCredentialStateRequest
import androidx.credentials.CreateRestoreCredentialRequest
import androidx.credentials.CreateRestoreCredentialResponse
import androidx.credentials.CredentialManager
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetRestoreCredentialOption
import androidx.credentials.RestoreCredential
import androidx.credentials.exceptions.restorecredential.E2eeUnavailableException
import androidx.credentials.exceptions.NoCredentialException
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import java.io.File

/**
 * Credential Manager의 Restore Credentials(새 기기 제로탭 로그인 복원)를 부르는 얇은 다리.
 * 서버와의 주고받기(WebAuthn 옵션·검증)는 Dart 쪽이 한다.
 * https://developer.android.com/identity/sign-in/restore-credentials-implementation
 */
class JoonRestoreCredentialsPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "joon_restore_credentials")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        scope.cancel()
    }

    // 기기별 표시(키를 만들었음·복원을 시도했음). noBackupFilesDir는 자동 백업에서 빠진다 —
    // 백업되면 새 기기가 "이미 했다"고 보고 자기 키를 만들거나 복원하지 않는다.
    private fun marker(name: String) = File(context.noBackupFilesDir, "joon_restore_credentials_$name")

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isSupported" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
            "readMarker" -> result.success(
                marker(call.argument<String>("name")!!).takeIf { it.exists() }?.readText(),
            )
            "writeMarker" -> {
                marker(call.argument<String>("name")!!).writeText(call.argument<String>("value")!!)
                result.success(null)
            }
            "create" -> run(result) { create(call.arguments as String) }
            "get" -> run(result) { get(call.arguments as String) }
            "clear" -> run(result) {
                val manager = CredentialManager.create(context)
                manager.clearCredentialState(
                    ClearCredentialStateRequest(ClearCredentialStateRequest.TYPE_CLEAR_RESTORE_CREDENTIAL),
                )
                marker("key").delete()
                null
            }
            else -> result.notImplemented()
        }
    }

    private fun run(result: MethodChannel.Result, block: suspend () -> Any?) {
        scope.launch {
            try {
                result.success(block())
            } catch (e: Exception) {
                // 메시지에 키·토큰은 들어 있지 않다(예외 종류·설명뿐)
                result.error(e.javaClass.simpleName, e.message, null)
            }
        }
    }

    /** 등록 옵션(JSON) → 등록 응답(JSON). 클라우드 백업(E2EE)이 안 되는 기기는 기기 간 전송 전용 키로. */
    private suspend fun create(requestJson: String): String {
        val manager = CredentialManager.create(context)
        val response = try {
            manager.createCredential(context, CreateRestoreCredentialRequest(requestJson))
        } catch (e: E2eeUnavailableException) {
            manager.createCredential(
                context,
                CreateRestoreCredentialRequest(requestJson, isCloudBackupEnabled = false),
            )
        }
        return (response as CreateRestoreCredentialResponse).responseJson
    }

    /** 인증 옵션(JSON) → 인증 응답(JSON). 이 기기에 복원 키가 없으면 null. */
    private suspend fun get(requestJson: String): String? {
        val manager = CredentialManager.create(context)
        return try {
            val response = manager.getCredential(
                context,
                GetCredentialRequest(listOf(GetRestoreCredentialOption(requestJson))),
            )
            (response.credential as? RestoreCredential)?.authenticationResponseJson
        } catch (e: NoCredentialException) {
            null
        }
    }
}

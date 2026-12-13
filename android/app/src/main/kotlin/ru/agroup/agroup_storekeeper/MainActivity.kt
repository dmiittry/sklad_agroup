package ru.agroup.agroup_storekeeper

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import android.content.pm.PackageManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build

class MainActivity : FlutterActivity(), EventChannel.StreamHandler {
    private var sink: EventChannel.EventSink? = null
    private var registered = false
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val code = intent?.getStringExtra("barcode")
                ?: intent?.getStringExtra("barcode_string")
                ?: intent?.getStringExtra("android.intent.extra.SCAN_BARCODESCAN")
                ?: intent?.getByteArrayExtra("barocode")?.toString(Charsets.UTF_8)
            if (!code.isNullOrBlank() && code.length <= 150) sink?.success(code.trim())
        }
    }
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "agroup_storekeeper/barcodes").setStreamHandler(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "agroup_storekeeper/app_info").setMethodCallHandler { call, result ->
            if (call.method != "getBuildInfo") {
                result.notImplemented()
            } else {
                val info = if (Build.VERSION.SDK_INT >= 33) {
                    packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0))
                } else {
                    @Suppress("DEPRECATION")
                    packageManager.getPackageInfo(packageName, 0)
                }
                val code = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else {
                    @Suppress("DEPRECATION")
                    info.versionCode.toLong()
                }
                result.success(mapOf("version" to (info.versionName ?: ""), "build" to code.toString(), "package" to packageName))
            }
        }
    }
    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
        val filter = IntentFilter("ru.agroup.storekeeper.SCAN")
        filter.addAction("android.intent.ACTION_DECODE_DATA")
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
        else registerReceiver(receiver, filter)
        registered = true
    }
    override fun onCancel(arguments: Any?) {
        if (registered) unregisterReceiver(receiver)
        registered = false
        sink = null
    }
    override fun onDestroy() {
        if (registered) unregisterReceiver(receiver)
        registered = false
        super.onDestroy()
    }
}

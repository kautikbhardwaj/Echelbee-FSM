package `in`.echelbee.fsm

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.os.PowerManager
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.google.android.gms.tasks.Tasks
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FirebaseFirestore
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.TimeUnit

/** Runs only against explicitly selected loopback emulators and synthetic QA accounts. */
@RunWith(AndroidJUnit4::class)
class LocationLifecycleInstrumentedTest {
    private val instrumentation=InstrumentationRegistry.getInstrumentation()
    private val context get()=instrumentation.targetContext
    private val uid="qa61_second"
    private val rest="http://10.0.2.2:8080/v1/projects/ech-el-bee-fsm/databases/(default)/documents/"
    private fun shell(command:String){android.os.ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).bufferedReader().use{it.readText()}}
    private fun read(record:String):JSONObject {
        val connection=URL(rest+record).openConnection() as HttpURLConnection
        connection.setRequestProperty("Authorization","Bearer owner");connection.connectTimeout=5000;connection.readTimeout=5000
        return try {if(connection.responseCode==404)JSONObject()else JSONObject(connection.inputStream.bufferedReader().readText()).optJSONObject("fields")?:JSONObject()}finally{connection.disconnect()}
    }
    private fun write(record:String,fields:Map<String,Any>) {
        val values=JSONObject();for((key,value)in fields){val item=JSONObject();when(value){is Date->item.put("timestampValue",SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'",Locale.US).apply{timeZone=TimeZone.getTimeZone("UTC")}.format(value));is Boolean->item.put("booleanValue",value);is Number->item.put("integerValue",value.toString());else->item.put("stringValue",value.toString())};values.put(key,item)}
        val connection=URL(rest+record).openConnection() as HttpURLConnection;connection.requestMethod="PATCH";connection.doOutput=true;connection.setRequestProperty("Authorization","Bearer owner");connection.setRequestProperty("Content-Type","application/json");connection.connectTimeout=5000;connection.readTimeout=5000
        try{connection.outputStream.use{it.write(JSONObject().put("fields",values).toString().toByteArray())};assertTrue("Synthetic emulator fixture write failed",connection.responseCode in 200..299)}finally{connection.disconnect()}
    }
    private fun until(message:String,seconds:Int=35,predicate:()->Boolean){val end=System.currentTimeMillis()+seconds*1000;while(System.currentTimeMillis()<end){if(predicate())return;Thread.sleep(300)};fail(message)}
    private fun text(row:JSONObject,key:String)=row.optJSONObject(key)?.optString("stringValue").orEmpty()
    private fun count(row:JSONObject,key:String)=row.optJSONObject(key)?.optString("integerValue")?.toIntOrNull()?:0
    @Test fun freshGpsFailuresRecoveryAndCheckoutRespectTheShift() {
        val password=InstrumentationRegistry.getArguments().getString("qaPassword")
        assumeTrue("Explicit local QA credentials are required",!password.isNullOrBlank())
        check(BuildConfig.DEBUG)
        SupportMailSender.isolatedTest=true
        val auth=FirebaseAuth.getInstance();auth.useEmulator("10.0.2.2",9099)
        val db=FirebaseFirestore.getInstance();db.useEmulator("10.0.2.2",8080)
        Tasks.await(auth.signInWithEmailAndPassword("qasecond@users.echelbee.invalid",password!!),20,TimeUnit.SECONDS)
        val token=Tasks.await(auth.currentUser!!.getIdToken(false),20,TimeUnit.SECONDS).token!!
        val registration=JSONObject().put("deviceId","a".repeat(64)).put("hardwareDeviceId","b".repeat(64)).put("proof","c".repeat(64)).put("platform","android").put("deviceLabel","Isolated QA emulator").put("appVersion","1.1.45+61")
        val connection=URL("http://10.0.2.2:3001/fsm-api/claimEmployeeDevice").openConnection() as HttpURLConnection;connection.requestMethod="POST";connection.doOutput=true;connection.setRequestProperty("Authorization","Bearer $token");connection.setRequestProperty("Content-Type","application/json")
        val claim=try{connection.outputStream.use{it.write(registration.toString().toByteArray())};assertEquals("Synthetic device claim failed",200,connection.responseCode);JSONObject(connection.inputStream.bufferedReader().readText()).getJSONObject("data")}finally{connection.disconnect()}
        if(!claim.isNull("token"))Tasks.await(auth.signInWithCustomToken(claim.getString("token")),20,TimeUnit.SECONDS)
        val session=claim.getString("sessionId")
        val day=SimpleDateFormat("yyyy-MM-dd",Locale.US).apply{timeZone=TimeZone.getTimeZone("Asia/Kolkata")}.format(Date())
        val settings=context.getSharedPreferences("echelbee_location_tracking",Context.MODE_PRIVATE)
        val notifications=context.getSystemService(NotificationManager::class.java)
        fun start(){context.startForegroundService(Intent(context,EmployeeLocationService::class.java).setAction(EmployeeLocationService.ACTION_START).putExtra(EmployeeLocationService.EXTRA_UID,uid).putExtra(EmployeeLocationService.EXTRA_EMPLOYEE_NAME,"Synthetic QA Engineer").putExtra(EmployeeLocationService.EXTRA_SESSION_ID,session))}
        instrumentation.uiAutomation.adoptShellPermissionIdentity("android.permission.START_FOREGROUND_SERVICES_FROM_BACKGROUND","android.permission.ACCESS_FINE_LOCATION","android.permission.ACCESS_COARSE_LOCATION","android.permission.ACCESS_BACKGROUND_LOCATION")
        try{
            shell("cmd location set-location-enabled true")
            // Repeated test runs must not retain the prior run's checkout.
            write("attendance/${uid}_${day}_out",mapOf("userId" to uid,"workDate" to day,"eventType" to "checkOut","voided" to true,"eventAt" to Date(),"createdAt" to Date(),"authSessionId" to session))
            Tasks.await(db.document("attendance/${uid}_${day}_out").get(com.google.firebase.firestore.Source.SERVER),15,TimeUnit.SECONDS)
            write("attendance/${uid}_${day}_in",mapOf("userId" to uid,"workDate" to day,"eventType" to "checkIn","eventAt" to Date(),"createdAt" to Date(),"authSessionId" to session))
            val began=System.currentTimeMillis();start()
            until("A fresh GPS fix did not reach the online database",60){settings.getLong("last_location_synced_at_$uid",0)>began}
            until("Tracking notice must be present during the active shift",15){notifications.activeNotifications.any{it.id==4207}}
            // Exercise the native service without a visible Flutter activity.
            shell("dumpsys deviceidle whitelist +in.echelbee.fsm")
            shell("input keyevent 223") // KEYCODE_SLEEP, never toggles the display on.
            shell("dumpsys deviceidle force-idle")
            val power=context.getSystemService(PowerManager::class.java)
            until("Emulator screen did not switch off",10){!power.isInteractive}
            val latest=Tasks.await(db.document("currentLocations/$uid").get(com.google.firebase.firestore.Source.SERVER),15,TimeUnit.SECONDS)
            val rejectedId="${uid}_qa67_rejected_old_capture"
            val rejected=latest.data!! + mapOf("workDate" to "2000-01-01", "attendanceSessionId" to "${uid}_2000-01-01", "eventId" to rejectedId)
            val rejectedFile=LocationOutbox.persist(context,uid,rejectedId,rejected)
            assertNotNull("Failed to prepare synthetic rejected outbox entry",rejectedFile)
            val asleepRequest="qa67_screen_off_"+System.nanoTime().toString(16)
            val requestTime=Date()
            write("locationRequestEvents/$asleepRequest",mapOf("userId" to uid,"requestId" to asleepRequest,"requestedByUid" to "qa61_admin","attemptNumber" to 1,"attemptDate" to day,"timeoutSeconds" to 45,"status" to "pending","requestedAt" to requestTime,"createdAt" to requestTime))
            write("locationRequests/$uid",mapOf("userId" to uid,"requestId" to asleepRequest,"requestedByUid" to "qa61_admin","attemptCount" to 1,"attemptDate" to day,"timeoutSeconds" to 45,"status" to "pending","requestedAt" to requestTime,"consecutiveFailureCount" to 0,"failureThreshold" to 3,"failureSequence" to "qa67_$day"))
            until("Screen-off admin fetch was not acknowledged on the server",60){
                val row=read("locationRequests/$uid")
                text(row,"requestId")==asleepRequest && text(row,"status")=="fulfilled"
            }
            assertFalse("Admin fetch unexpectedly required the display on",power.isInteractive)
            val manualSyncedAt=settings.getLong("last_location_synced_at_$uid",0)
            until("Automatic fix did not sync while the display stayed off",90){
                settings.getLong("last_location_synced_at_$uid",0)>manualSyncedAt &&
                    text(read("currentLocations/$uid"),"source")=="automatic"
            }
            assertFalse("Automatic sync unexpectedly required the display on",power.isInteractive)
            assertTrue("Rejected history must remain available for retry",rejectedFile!!.exists())
            rejectedFile.delete()
            shell("dumpsys deviceidle unforce")
            shell("input keyevent 224")
            val firstSync=settings.getLong("last_location_synced_at_$uid",0)
            shell("cmd location set-location-enabled false")
            Thread.sleep(700)
            for(attempt in 1..3){
                val request="qa61_request_"+System.nanoTime().toString(16);val now=Date();val prior=read("locationRequests/$uid")
                write("locationRequestEvents/$request",mapOf("userId" to uid,"requestId" to request,"requestedByUid" to "qa61_admin","attemptNumber" to attempt,"attemptDate" to day,"timeoutSeconds" to 15,"status" to "pending","requestedAt" to now,"createdAt" to now))
                write("locationRequests/$uid",mapOf("userId" to uid,"requestId" to request,"requestedByUid" to "qa61_admin","attemptCount" to attempt,"attemptDate" to day,"timeoutSeconds" to 15,"status" to "pending","requestedAt" to now,"consecutiveFailureCount" to count(prior,"consecutiveFailureCount"),"failureThreshold" to 3,"failureSequence" to "qa61_$day"))
                until("GPS-off admin request did not record its actual reason"){val row=read("locationRequests/$uid");text(row,"requestId")==request&&text(row,"status")=="unavailable"&&text(row,"failureReason")=="device_location_off"}
            }
            until("Three failed attempts did not create the support incident"){count(read("locationFailureStates/${uid}_location_not_updated"),"count")>=3}
            val alert=text(read("locationFailureStates/${uid}_location_not_updated"),"alertId");assertTrue(alert.isNotEmpty())
            until("Support incident was not accepted by the isolated mail receiver"){text(read("supportAlerts/$alert"),"emailStatus")=="sent"}
            shell("cmd location set-location-enabled true");start()
            until("Successful GPS recovery did not reset the failure counter",60){settings.getLong("last_location_synced_at_$uid",0)>firstSync&&count(read("locationFailureStates/${uid}_location_not_updated"),"count")==0}
            write("attendance/${uid}_${day}_out",mapOf("userId" to uid,"workDate" to day,"eventType" to "checkOut","eventAt" to Date(),"createdAt" to Date(),"authSessionId" to session))
            until("Tracking notification remained after checkout"){notifications.activeNotifications.none{it.id==4207}}
            // An already captured encrypted queue item may finish uploading
            // after checkout. Capture time, not upload acknowledgement time,
            // determines whether tracking continued beyond the shift.
            val stopped=settings.getLong("last_location_at_$uid",0);Thread.sleep(3500)
            assertEquals("No new location may be captured after checkout",stopped,settings.getLong("last_location_at_$uid",0))
            assertTrue("Tracking notice returned after checkout",notifications.activeNotifications.none{it.id==4207})
        }finally{shell("dumpsys deviceidle unforce");shell("input keyevent 224");shell("cmd location set-location-enabled true");context.stopService(Intent(context,EmployeeLocationService::class.java));instrumentation.uiAutomation.dropShellPermissionIdentity();auth.signOut()}
    }
}

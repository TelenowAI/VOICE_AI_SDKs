// A small clinic app, to try the help on the screen on a real phone: a home screen, a form with a list to choose from and a
// question before it books, bookings behind a login. Your agent sees each of them and helps there.
//
// The app is Compose; the list of bookings (`Bookings.kt`) is ordinary views, so that both are tried. Of ours are only
// `AgentHelpEffect` beside the app, the names of the screens, and `agentChoice` and `agentPrivate` once each.
// How to run it: README.md in this folder.
package ai.telenow.example

import ai.telenow.sdk.CallState
import ai.telenow.sdk.TelenowCall
import ai.telenow.sdk.TelenowCallOptions
import ai.telenow.sdk.help.AgentHelpEffect
import ai.telenow.sdk.help.AppScreen
import ai.telenow.sdk.help.agentChoice
import ai.telenow.sdk.help.agentPrivate
import ai.telenow.sdk.help.agentScreen
import android.Manifest
import android.app.Application
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONException
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/** Where `start-call.mjs` runs: with `adb reverse tcp:4000 tcp:4000` the phone finds it here. */
var backend = "http://localhost:4000"

val doctors = listOf("Dr Rao", "Dr Iyer", "Dr Khan")

/** What the app knows. It outlives the turning of the phone, and the call with it. */
class Clinic(private val app: Application) : AndroidViewModel(app) {
    var tab by mutableStateOf("Home")
    var loggedIn by mutableStateOf(false)
    var booked by mutableStateOf("")
    var call by mutableStateOf<TelenowCall?>(null)
        private set
    var state by mutableStateOf("")

    fun talk() {
        viewModelScope.launch {
            val session = try {
                withContext(Dispatchers.IO) {
                    val request = URL(backend).openConnection() as HttpURLConnection
                    request.requestMethod = "POST"
                    JSONObject(request.inputStream.bufferedReader().readText())
                }
            } catch (why: IOException) {
                state = "$why"
                return@launch
            } catch (why: JSONException) {
                state = "$why"
                return@launch
            }
            val next = TelenowCall(app, TelenowCallOptions(sessionId = session.getString("sessionId"), websocketUrl = session.getString("websocketUrl")))
            next.onState = {
                state = it.name.lowercase()
                if (it == CallState.ENDED || it == CallState.ERROR) call = null
            }
            next.onError = { state = "${it.message}" }
            call = next
            next.start()
        }
    }

    override fun onCleared() { call?.stop() }
}

class ClinicActivity : ComponentActivity() {
    override fun onCreate(saved: Bundle?) {
        super.onCreate(saved)
        setContent { MaterialTheme { App() } }
    }
}

@Composable
fun App(clinic: Clinic = viewModel()) {
    AgentHelpEffect(
        call = clinic.call,
        screens = listOf(
            AppScreen("Home"),
            AppScreen("Book a visit", about = "choose a doctor and a time"),
            AppScreen("My bookings", about = "your visits, and how to cancel one", login = !clinic.loggedIn),
        ),
        open = { clinic.tab = it },
        color = Color(0xFFE11D48),
    )
    Scaffold(
        bottomBar = {
            NavigationBar {
                for ((name, sign) in listOf("Home" to "⌂", "Book a visit" to "✎", "My bookings" to "≡")) {
                    NavigationBarItem(selected = clinic.tab == name, onClick = { clinic.tab = name }, icon = { Text(sign, Modifier.agentPrivate()) }, label = { Text(name) })
                }
            }
        },
    ) { edges ->
        // What the user sees may be another screen than the one they asked for.
        val shown = if (clinic.tab == "My bookings" && !clinic.loggedIn) "Log in" else clinic.tab
        Box(Modifier.padding(edges).agentScreen(shown)) {
            when (shown) {
                "Book a visit" -> Book(onBooked = { doctor -> clinic.booked = doctor; clinic.tab = "My bookings" })
                "My bookings" -> Visits(clinic.booked)
                "Log in" -> Login(onLogin = { clinic.loggedIn = true })
                else -> Home(clinic)
            }
        }
    }
}

@Composable
private fun Home(clinic: Clinic) {
    // The user is asked for the microphone when they want to talk, and not before.
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { may ->
        if (may) clinic.talk() else clinic.state = "Without the microphone we cannot hear you."
    }
    Column(Modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Text("Lotus Clinic", Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineMedium)
        val call = clinic.call
        Button(onClick = { if (call == null) ask.launch(Manifest.permission.RECORD_AUDIO) else call.stop() }) { Text(if (call == null) "Talk to us" else "End the call") }
        Text(clinic.state)
    }
}

@Composable
private fun Book(onBooked: (String) -> Unit) {
    var name by remember { mutableStateOf("") }
    var phone by remember { mutableStateOf("") }
    var notes by remember { mutableStateOf("") }
    var card by remember { mutableStateOf("") }
    var doctor by remember { mutableStateOf("") }
    var remind by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf("") }
    var asks by remember { mutableStateOf(false) }

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        OutlinedTextField(name, { name = it }, Modifier.fillMaxWidth(), label = { Text("Full name") }, singleLine = true)
        // The app writes a number in its own way, and the agent hears how.
        OutlinedTextField(phone, { now ->
            val digits = now.filter(Char::isDigit)
            phone = if (digits.length > 5) "${digits.take(5)} ${digits.drop(5)}" else digits
        }, Modifier.fillMaxWidth(), label = { Text("Phone") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone))
        OutlinedTextField(notes, { notes = it }, Modifier.fillMaxWidth(), label = { Text("Anything we should know?") })
        // A choice of your own making. The agent does not see from the outside that these belong together.
        Row(Modifier.agentChoice("Doctor", doctors, doctor) { doctor = it }, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (one in doctors) {
                Text(one, Modifier.border(if (one == doctor) 2.dp else 1.dp, if (one == doctor) Color(0xFF0F766E) else Color.Gray).clickable { doctor = one }.padding(12.dp))
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("Remind me by SMS")
            Switch(remind, { remind = it })
        }
        // The agent points at it, and only the user fills it in.
        OutlinedTextField(card, { card = it }, Modifier.fillMaxWidth(), label = { Text("Card number") }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
        Text("How we work. This part is long, so that the button below is out of sight.", Modifier.fillMaxWidth().height(900.dp))
        if (error.isNotEmpty()) Text(error, Modifier.semantics { liveRegion = LiveRegionMode.Polite }, color = MaterialTheme.colorScheme.error)
        Button(onClick = {
            error = if (name.isBlank() || doctor.isEmpty()) "Please fill in your name and the doctor." else ""
            asks = error.isEmpty()
        }) { Text("Book") }
    }
    if (asks) {
        AlertDialog(
            onDismissRequest = { asks = false },
            title = { Text("Book with $doctor?") },
            dismissButton = { TextButton(onClick = { asks = false }) { Text("Not yet") } },
            confirmButton = { Button(onClick = { asks = false; onBooked(doctor) }) { Text("Yes, book it") } },
        )
    }
}

@Composable
private fun Login(onLogin: () -> Unit) {
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    Column(Modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        OutlinedTextField(email, { email = it }, Modifier.fillMaxWidth(), label = { Text("Email") }, singleLine = true)
        OutlinedTextField(password, { password = it }, Modifier.fillMaxWidth(), label = { Text("Password") }, singleLine = true, visualTransformation = PasswordVisualTransformation())
        Button(onClick = onLogin) { Text("Log in") }
    }
}

@Composable
private fun Visits(booked: String) {
    Column(Modifier.fillMaxSize()) {
        // The agent does not know that this is here.
        TextButton(onClick = {}, Modifier.agentPrivate()) { Text("Blood group: B+") }
        if (booked.isNotEmpty()) Text("Booked with $booked", Modifier.padding(16.dp).semantics { liveRegion = LiveRegionMode.Polite })
        AndroidView(::visitList, Modifier.fillMaxSize())
    }
}

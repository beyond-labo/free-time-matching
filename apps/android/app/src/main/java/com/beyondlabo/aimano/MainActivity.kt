package com.beyondlabo.aimano

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import com.beyondlabo.aimano.friendship.domain.InviteLink

class MainActivity : ComponentActivity() {
    private var openedInviteCode by mutableStateOf<String?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) receive(intent)
        setContent { HimatchApp(openedInviteCode = openedInviteCode) }
    }

    // singleTop: a link opened while the app is running arrives here instead of a new screen.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receive(intent)
    }

    private fun receive(intent: Intent?) {
        if (intent?.action != Intent.ACTION_VIEW) return
        intent.dataString?.let(InviteLink::code)?.let { openedInviteCode = it }
    }
}

@Composable
fun HimatchApp(openedInviteCode: String? = null) {
    // Kept across rotation: the intent is not re-read after the first creation.
    var inviteCode by rememberSaveable { mutableStateOf<String?>(null) }
    if (openedInviteCode != null && openedInviteCode != inviteCode) inviteCode = openedInviteCode

    MaterialTheme {
        Surface(modifier = Modifier.fillMaxSize()) {
            val code = inviteCode
            if (code != null) {
                ReceivedInvite(code)
            } else {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center,
                ) {
                    Text(text = welcomeMessage())
                    Text(text = "Android CI/CD is ready")
                }
            }
        }
    }
}

/** The invite code handed over by a shared link, ready to copy until friend requests exist on Android. */
@Composable
private fun ReceivedInvite(code: String) {
    val context = LocalContext.current
    val label = stringResource(R.string.invite_code_label)
    Column(
        modifier = Modifier.fillMaxSize().padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically),
    ) {
        Text(text = stringResource(R.string.invite_received_title), style = MaterialTheme.typography.titleLarge)
        SelectionContainer {
            Text(text = code, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold)
        }
        Button(onClick = {
            context.getSystemService(ClipboardManager::class.java)
                ?.setPrimaryClip(ClipData.newPlainText(label, code))
        }) {
            Text(text = stringResource(R.string.invite_copy_code))
        }
        Text(
            text = stringResource(R.string.invite_android_pending),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

internal fun welcomeMessage(): String = "アイマノ"

@Preview(showBackground = true)
@Composable
private fun HimatchAppPreview() {
    HimatchApp()
}

@Preview(showBackground = true)
@Composable
private fun ReceivedInvitePreview() {
    HimatchApp(openedInviteCode = "HIMA-4PGK-Z8KY-B7YL-GHLU")
}

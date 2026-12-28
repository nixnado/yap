package com.yapdictate.android.ui.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.yapdictate.android.ui.theme.LocalFinish
import com.yapdictate.android.ui.theme.ribbon

/** The one thing a page is there for. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
internal fun RibbonButton(label: String, icon: ImageVector?, modifier: Modifier = Modifier, enabled: Boolean = true, busy: Boolean = false, onClick: () -> Unit) {
    val ink = if (LocalFinish.current.isFlowing) LocalFinish.current.onRibbon else MaterialTheme.colorScheme.onPrimary
    Row(
        modifier.height(58.dp).alpha(if (enabled) 1f else 0.45f).clip(CircleShape).ribbon(CircleShape, MaterialTheme.colorScheme.primary, forWords = true)
            .clickable(enabled = enabled && !busy, role = Role.Button, onClick = onClick).padding(horizontal = 18.dp),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically
    ) {
        if (busy) CircularProgressIndicator(Modifier.padding(end = 10.dp).size(20.dp), color = ink, strokeWidth = 2.5.dp)
        else if (icon != null) Icon(icon, null, Modifier.padding(end = 10.dp).size(20.dp), tint = ink)
        Text(label, style = MaterialTheme.typography.titleMediumEmphasized, color = ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

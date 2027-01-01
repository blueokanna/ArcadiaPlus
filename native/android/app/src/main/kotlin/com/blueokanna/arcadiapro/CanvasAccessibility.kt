package com.blueokanna.arcadiapro

import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.view.MotionEvent
import android.view.View
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityManager
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityNodeProvider
import org.json.JSONObject
import kotlin.math.ceil
import kotlin.math.floor

internal class CanvasAccessibility(
    private val view: View,
    private val read: () -> String?,
    private val activate: (String) -> Unit,
    private val scroll: (Boolean) -> Unit,
) : AccessibilityNodeProvider() {
    private data class Node(val id: Int, val key: String, val label: String, val token: String?,
        val enabled: Boolean, val selected: Boolean, val heading: Boolean, val bounds: Rect)

    private val manager = view.context.getSystemService(AccessibilityManager::class.java)
    val enabled: Boolean get() = manager.isEnabled
    private var source: String? = null
    private var nodes = emptyList<Node>()
    private var nextId = 1
    private var focused: Int? = null
    private var hovered: Int? = null
    private var forward = false
    private var back = false

    private fun update() {
        val json = read()
        if (source == json) return
        source = json
        val previous = nodes.associate { it.key to it.id }
        val tree = json?.let(::JSONObject)
        forward = tree?.optBoolean("scroll_forward") ?: false
        back = tree?.optBoolean("scroll_back") ?: false
        val items = tree?.getJSONArray("nodes")
        nodes = List(items?.length() ?: 0) { index ->
            val item = checkNotNull(items).getJSONObject(index)
            val bounds = item.getJSONArray("bounds")
            val key = item.getString("id")
            Node(previous[key] ?: nextId++, key, item.getString("label"),
                if (item.isNull("token")) null else item.getString("token"), item.getBoolean("enabled"),
                item.getBoolean("selected"), item.getBoolean("heading"), Rect(
                    floor(bounds.getDouble(0)).toInt(), floor(bounds.getDouble(1)).toInt(),
                    ceil(bounds.getDouble(2)).toInt(), ceil(bounds.getDouble(3)).toInt(),
                ))
        }
        if (nodes.none { it.id == focused }) focused = null
        if (nodes.none { it.id == hovered }) hovered = null
    }

    fun changed() {
        if (!enabled) return
        emit(AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED, View.NO_ID)
    }

    private fun emit(type: Int, id: Int) {
        if (!enabled) return
        val event = AccessibilityEvent.obtain(type)
        event.packageName = view.context.packageName
        event.className = view.javaClass.name
        event.setSource(view, id)
        if (type == AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED) {
            event.contentChangeTypes = AccessibilityEvent.CONTENT_CHANGE_TYPE_SUBTREE
        } else {
            nodes.firstOrNull { it.id == id }?.let { event.contentDescription = it.label }
        }
        view.parent?.requestSendAccessibilityEvent(view, event)
    }

    @Suppress("DEPRECATION")
    override fun createAccessibilityNodeInfo(virtualViewId: Int): AccessibilityNodeInfo? {
        update()
        if (virtualViewId == View.NO_ID) {
            return AccessibilityNodeInfo.obtain(view).also { info ->
                view.onInitializeAccessibilityNodeInfo(info)
                info.className = "android.widget.ScrollView"
                info.isScrollable = back || forward
                if (back) info.addAction(AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD)
                if (forward) info.addAction(AccessibilityNodeInfo.ACTION_SCROLL_FORWARD)
                nodes.forEach { info.addChild(view, it.id) }
            }
        }
        val node = nodes.firstOrNull { it.id == virtualViewId } ?: return null
        return AccessibilityNodeInfo.obtain().also { info ->
            info.setSource(view, node.id)
            info.setParent(view)
            info.packageName = view.context.packageName
            info.className = if (node.token == null) "android.widget.TextView" else "android.widget.Button"
            info.text = node.label
            info.isEnabled = node.enabled
            info.isSelected = node.selected
            info.isFocusable = true
            info.isVisibleToUser = view.isShown
            info.isAccessibilityFocused = node.id == focused
            if (Build.VERSION.SDK_INT >= 28) info.isHeading = node.heading
            info.setBoundsInParent(node.bounds)
            val origin = IntArray(2).also(view::getLocationOnScreen)
            info.setBoundsInScreen(Rect(node.bounds).apply { offset(origin[0], origin[1]) })
            if (node.enabled && node.token != null) {
                info.isClickable = true
                info.addAction(AccessibilityNodeInfo.ACTION_CLICK)
            }
            info.addAction(if (node.id == focused) AccessibilityNodeInfo.ACTION_CLEAR_ACCESSIBILITY_FOCUS
                else AccessibilityNodeInfo.ACTION_ACCESSIBILITY_FOCUS)
        }
    }

    override fun findFocus(focus: Int): AccessibilityNodeInfo? =
        if (focus == AccessibilityNodeInfo.FOCUS_ACCESSIBILITY) focused?.let(::createAccessibilityNodeInfo) else null

    override fun performAction(virtualViewId: Int, action: Int, arguments: Bundle?): Boolean {
        update()
        if (action == AccessibilityNodeInfo.ACTION_SCROLL_FORWARD && forward) { scroll(true); return true }
        if (action == AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD && back) { scroll(false); return true }
        val node = nodes.firstOrNull { it.id == virtualViewId } ?: return false
        when (action) {
            AccessibilityNodeInfo.ACTION_ACCESSIBILITY_FOCUS -> {
                if (focused == node.id) return false
                focused?.let { emit(AccessibilityEvent.TYPE_VIEW_ACCESSIBILITY_FOCUS_CLEARED, it) }
                focused = node.id
                emit(AccessibilityEvent.TYPE_VIEW_ACCESSIBILITY_FOCUSED, node.id)
            }
            AccessibilityNodeInfo.ACTION_CLEAR_ACCESSIBILITY_FOCUS -> {
                if (focused != node.id) return false
                focused = null
                emit(AccessibilityEvent.TYPE_VIEW_ACCESSIBILITY_FOCUS_CLEARED, node.id)
            }
            AccessibilityNodeInfo.ACTION_CLICK -> activate(node.token?.takeIf { node.enabled } ?: return false)
            else -> return false
        }
        return true
    }

    fun hover(event: MotionEvent): Boolean {
        if (!enabled || !manager.isTouchExplorationEnabled) return false
        update()
        val old = hovered
        hovered = when (event.actionMasked) {
            MotionEvent.ACTION_HOVER_ENTER, MotionEvent.ACTION_HOVER_MOVE -> nodes.asReversed()
                .firstOrNull { it.bounds.contains(event.x.toInt(), event.y.toInt()) }?.id
            MotionEvent.ACTION_HOVER_EXIT -> null
            else -> return false
        }
        if (old != hovered) {
            hovered?.let { emit(AccessibilityEvent.TYPE_VIEW_HOVER_ENTER, it) }
            old?.let { emit(AccessibilityEvent.TYPE_VIEW_HOVER_EXIT, it) }
        }
        return old != null || hovered != null
    }
}

# The speaker model's own code reaches into these from C++, by name.
-keep class com.k2fsa.sherpa.onnx.** { *; }

# Widgets remember what a button does by the name of its class, on the home screen, from one version to the next.
-keepnames class * implements androidx.glance.appwidget.action.ActionCallback
-keep class * implements androidx.glance.appwidget.action.ActionCallback { <init>(); }
-keepnames class * extends androidx.glance.appwidget.GlanceAppWidget

# Made by name, with nothing said to them, by the libraries they belong to. Their own rules keep the class
# but not the way to make one: the widgets' work queue and its database, and ML Kit's parts.
-keep class * extends androidx.room.RoomDatabase { <init>(); }
-keep class * extends androidx.work.InputMerger { <init>(); }
-keep class * extends androidx.work.ListenableWorker { <init>(android.content.Context, androidx.work.WorkerParameters); }
-keep class * implements androidx.startup.Initializer { <init>(); }
-keep class * implements com.google.firebase.components.ComponentRegistrar { <init>(); }

# What a crash says should still say where.
-keepattributes SourceFile,LineNumberTable

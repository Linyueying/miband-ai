package android.content;

/** 测试用最小 Context 桩：只保留 core/ 里真正用到的三个方法。 */
public abstract class Context {

    public static final int MODE_PRIVATE = 0;

    public abstract SharedPreferences getSharedPreferences(String name, int mode);

    public abstract Context getApplicationContext();

    public abstract String getPackageName();
}

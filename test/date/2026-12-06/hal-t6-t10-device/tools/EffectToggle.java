import java.lang.reflect.Constructor;
import java.lang.reflect.Method;
import java.util.UUID;

/** 挂第二个 AudioEffect 句柄（同 type/uuid/session），用停用/启用触发框架 RESET。 */
public class EffectToggle {
    public static void main(String[] args) throws Exception {
        String action = args.length > 0 ? args[0] : "cycle";
        int holdMs = args.length > 1 ? Integer.parseInt(args[1]) : 4000;
        UUID type = UUID.fromString("0bed4300-ddd6-11db-8f34-0002a5d5c51b");
        UUID impl = UUID.fromString("a1c9d2e4-7f3b-4b8e-9d21-6e5a4c3b2f10");
        Class<?> cls = Class.forName("android.media.audiofx.AudioEffect");
        Constructor<?> ctor = cls.getDeclaredConstructor(UUID.class, UUID.class, int.class, int.class);
        ctor.setAccessible(true);
        Method getId = cls.getMethod("getId");
        Method getEnabled = cls.getMethod("getEnabled");
        Method setEnabled = cls.getMethod("setEnabled", boolean.class);
        Method release = cls.getMethod("release");

        System.out.println("[Toggle] attach session 0 ...");
        Object ef = ctor.newInstance(type, impl, 0, 0);
        System.out.println("[Toggle] id=" + getId.invoke(ef) + " enabled=" + getEnabled.invoke(ef));

        if (!action.equals("attach")) {
            System.out.println("[Toggle] disable ...");
            setEnabled.invoke(ef, false);
            System.out.println("[Toggle] enabled=" + getEnabled.invoke(ef));
            Thread.sleep(holdMs);
        }
        if (action.equals("cycle") || action.equals("enable")) {
            System.out.println("[Toggle] enable ...");
            setEnabled.invoke(ef, true);
            System.out.println("[Toggle] enabled=" + getEnabled.invoke(ef));
            Thread.sleep(holdMs);
        }
        release.invoke(ef);
        System.out.println("[Toggle] released");
    }
}

// Serein (cliente nativo de Discord, github.com/ViceVerse-cz/Serein) no tiene
// el RPC de Discord: su pipe discord-ipc solo acepta SET_ACTIVITY y contesta
// error a todo lo demas. Lo que si tiene es la UI en egui con AccessKit, que
// Windows expone por UI Automation. Las teclas tocan esos botones igual que un
// lector de pantalla: sin simular teclas ni robar el foco.
//
// Verificado contra Serein en vivo (2026-12-18):
// - Ensordecer/Dejar de ensordecer y Share your screen/Stop sharing son
//   botones con TogglePattern; ToggleState On = activo. El nombre cambia con
//   el estado, por eso el estado se lee de ToggleState y no del nombre.
// - La vista de llamada repite "Deafen"/"Share your screen" como botones
//   Invoke; se ignoran filtrando por TogglePattern.
// - Share your screen abre un selector; "Compartir pantalla" arranca con la
//   fuente que este preseleccionada (Serein recuerda la ultima).
// - Con la ventana minimizada el toque se pierde sin error (egui no procesa
//   la accion). Restaurarla un instante a veces le dio el foco a Serein, asi
//   que en ese caso no se toca nada y la tecla avisa.
//
// Los nombres dependen del idioma de Serein; hoy mezcla castellano e ingles.

using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Automation;

namespace StreamDeckAudio
{
    internal sealed class SereinState
    {
        public bool Deaf;
        public bool InCall;
        public bool Sharing;
    }

    internal static class SereinUia
    {
        private static readonly string[] DeafNames = { "Ensordecer", "Dejar de ensordecer", "Deafen", "Undeafen" };
        private static readonly string[] ShareNames = { "Share your screen", "Stop sharing" };
        private static readonly string[] StartShareNames = { "Compartir pantalla", "Share screen" };

        [DllImport("user32.dll")]
        private static extern bool IsIconic(IntPtr hwnd);

        public static bool Running()
        {
            return Process.GetProcessesByName("serein").Length > 0;
        }

        // Null si Serein no esta abierto o su ventana no expone los controles
        // de voz (todavia cargando, sesion cerrada).
        public static SereinState Read()
        {
            AutomationElement window = FindWindow();
            if (window == null) return null;

            AutomationElement deaf = FindToggle(window, DeafNames);
            if (deaf == null) return null;

            AutomationElement share = FindToggle(window, ShareNames);
            return new SereinState
            {
                Deaf = IsOn(deaf),
                InCall = share != null,
                Sharing = share != null && IsOn(share),
            };
        }

        public static bool SetDeaf(bool on, out string error)
        {
            AutomationElement window;
            if (!Usable(out window, out error)) return false;

            AutomationElement deaf = FindToggle(window, DeafNames);
            if (deaf == null) { error = "no aparece el boton de ensordecer"; return false; }
            if (IsOn(deaf) == on) return true;

            Toggle(deaf);
            return true;
        }

        public static bool ToggleScreenShare(out string error)
        {
            AutomationElement window;
            if (!Usable(out window, out error)) return false;

            AutomationElement share = FindToggle(window, ShareNames);
            if (share == null) { error = "no hay llamada de voz activa"; return false; }

            if (IsOn(share))
            {
                Toggle(share);
                return true;
            }

            Toggle(share);
            AutomationElement start = WaitFor(window, StartShareNames, 3000);
            if (start == null) { error = "no aparecio el selector de pantalla"; return false; }
            ((InvokePattern)start.GetCurrentPattern(InvokePattern.Pattern)).Invoke();
            return true;
        }

        private static bool Usable(out AutomationElement window, out string error)
        {
            window = FindWindow();
            if (window == null) { error = "Serein no esta abierto"; return false; }

            if (IsIconic(new IntPtr(window.Current.NativeWindowHandle)))
            {
                error = "Serein esta minimizado; con la ventana minimizada ignora los botones";
                return false;
            }

            error = null;
            return true;
        }

        private static AutomationElement FindWindow()
        {
            foreach (Process process in Process.GetProcessesByName("serein"))
            {
                using (process)
                {
                    AutomationElement window = AutomationElement.RootElement.FindFirst(TreeScope.Children,
                        new AndCondition(
                            new PropertyCondition(AutomationElement.ProcessIdProperty, process.Id),
                            new PropertyCondition(AutomationElement.FrameworkIdProperty, "AccessKit")));
                    if (window != null) return window;
                }
            }
            return null;
        }

        private static AutomationElement FindToggle(AutomationElement window, string[] names)
        {
            Condition[] byName = new Condition[names.Length];
            for (int i = 0; i < names.Length; i++)
                byName[i] = new PropertyCondition(AutomationElement.NameProperty, names[i]);

            AutomationElementCollection found = window.FindAll(TreeScope.Descendants,
                new AndCondition(
                    new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Button),
                    new PropertyCondition(AutomationElement.IsTogglePatternAvailableProperty, true),
                    new OrCondition(byName)));
            return found.Count > 0 ? found[0] : null;
        }

        private static AutomationElement WaitFor(AutomationElement window, string[] names, int timeoutMs)
        {
            Condition[] byName = new Condition[names.Length];
            for (int i = 0; i < names.Length; i++)
                byName[i] = new PropertyCondition(AutomationElement.NameProperty, names[i]);
            Condition wanted = new AndCondition(
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Button),
                new PropertyCondition(AutomationElement.IsInvokePatternAvailableProperty, true),
                new OrCondition(byName));

            Stopwatch clock = Stopwatch.StartNew();
            while (clock.ElapsedMilliseconds < timeoutMs)
            {
                AutomationElement element = window.FindFirst(TreeScope.Descendants, wanted);
                if (element != null) return element;
                Thread.Sleep(100);
            }
            return null;
        }

        private static bool IsOn(AutomationElement element)
        {
            object state = element.GetCurrentPropertyValue(TogglePattern.ToggleStateProperty);
            return state is ToggleState && (ToggleState)state == ToggleState.On;
        }

        private static void Toggle(AutomationElement element)
        {
            ((TogglePattern)element.GetCurrentPattern(TogglePattern.Pattern)).Toggle();
        }
    }
}

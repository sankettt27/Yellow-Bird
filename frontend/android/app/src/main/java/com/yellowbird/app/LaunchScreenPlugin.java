package com.yellowbird.app;

import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;

@CapacitorPlugin(name = "LaunchScreen")
public class LaunchScreenPlugin extends Plugin {
    @PluginMethod
    public void ready(PluginCall call) {
        ((MainActivity) getActivity()).dismissLaunchImage();
        call.resolve();
    }
}

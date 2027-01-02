package com.binoy.macpdf

import android.app.Application
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader

class MacPDFApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        PDFBoxResourceLoader.init(this)
    }
}

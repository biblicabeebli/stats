//
//  LineBarGraph.swift
//  Kit
//

import Cocoa

// One line graph per value (CPU core), placed side by side like the partitions of BarChart.
public class LineBarGraph: WidgetWrapper {
    private var labelState: Bool = false
    private var boxState: Bool = true
    private var frameState: Bool = false
    private var heightScale: Int = 100
    private var graphWidthState: Int = 0
    private var gradientFillState: Bool = true
    private var colorState: SColor = .utilization
    private var separatorColorState: SColor = .clear
    private var scaleState: Scale = .none
    private var oversampleState: String = "2"
    private var spacerState: Int = 1
    
    private var _charts: [LineChartView] = []
    private var _values: [Double] = []
    private var _smoothed: [Double] = []
    private var _groupStarts: Set<Int> = []
    
    private var colors: [SColor] = SColor.allCases.filter({ $0 != SColor.cluster })
    private let letterWidth: CGFloat = 6.0
    private var labelCharts: [NSAttributedString] = []
    
    private let oversampleNumbers: [KeyValue_p] = [
        KeyValue_t(key: "0.5", value: "0.5x"),
        KeyValue_t(key: "1", value: "1x"),
        KeyValue_t(key: "1.5", value: "1.5x"),
        KeyValue_t(key: "2", value: "2x"),
        KeyValue_t(key: "2.5", value: "2.5x"),
        KeyValue_t(key: "3", value: "3x")
    ]
    
    private var boxSettingsView: NSSwitch? = nil
    private var frameSettingsView: NSSwitch? = nil
    
    public init(title: String, config: NSDictionary?, preview: Bool = false) {
        var widgetTitle: String = title
        if let config {
            if let titleFromConfig = config["Title"] as? String {
                widgetTitle = titleFromConfig
            }
            if let label = config["Label"] as? Bool {
                self.labelState = label
            }
            if let box = config["Box"] as? Bool {
                self.boxState = box
            }
            if let unsupportedColors = config["Unsupported colors"] as? [String] {
                self.colors = self.colors.filter{ !unsupportedColors.contains($0.key) }
            }
            if let color = config["Color"] as? String,
               let defaultColor = self.colors.first(where: { $0.key == color }) {
                self.colorState = defaultColor
            }
        }
        
        super.init(.lineBarGraph, title: widgetTitle, frame: CGRect(
            x: Constants.Widget.margin.x,
            y: Constants.Widget.margin.y,
            width: Constants.Widget.width + (2*Constants.Widget.margin.x),
            height: Constants.Widget.height - (2*Constants.Widget.margin.y)
        ))
        
        self.canDrawConcurrently = true
        
        if !preview {
            self.boxState = Store.shared.bool(key: self.key("box"), defaultValue: self.boxState)
            self.frameState = Store.shared.bool(key: self.key("frame"), defaultValue: self.frameState)
            self.heightScale = Store.shared.int(key: self.key("heightScale"), defaultValue: self.heightScale)
            self.setHeight(CGFloat(self.heightScale) / 100)
            self.graphWidthState = Store.shared.int(
                key: self.key("graphWidthPx"), defaultValue: self.graphWidthState
            )
            self.labelState = Store.shared.bool(key: self.key("label"), defaultValue: self.labelState)
            self.gradientFillState = Store.shared.bool(
                key: self.key("gradientFill"), defaultValue: self.gradientFillState
            )
            self.colorState = SColor.fromString(
                Store.shared.string(key: self.key("color"), defaultValue: self.colorState.key)
            )
            self.separatorColorState = SColor.fromString(
                Store.shared.string(key: self.key("separatorColor"), defaultValue: self.separatorColorState.key)
            )
            self.scaleState = Scale.fromString(
                Store.shared.string(key: self.key("scale"), defaultValue: self.scaleState.key)
            )
            self.oversampleState = Store.shared.string(key: self.key("oversample"), defaultValue: self.oversampleState)
            self.spacerState = Store.shared.int(key: self.key("spacer"), defaultValue: self.spacerState)
        }
        
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let stringAttributes = [
            NSAttributedString.Key.font: NSFont.systemFont(ofSize: 7, weight: .regular),
            NSAttributedString.Key.foregroundColor: NSColor.textColor,
            NSAttributedString.Key.paragraphStyle: style
        ]
        for char in String(self.title.prefix(3)).uppercased().reversed() {
            self.labelCharts.append(NSAttributedString(string: "\(char)", attributes: stringAttributes))
        }
        
        if preview {
            var values: [Double] = [0.36, 0.28, 0.32, 0.26]
            if let previewConfig = config?["Preview"] as? NSDictionary, let value = previewConfig["Value"] as? String {
                values = value.split(separator: ",").map{ Double($0) ?? 0 }
            }
            let num = self.samples(count: values.count)
            self._charts = values.map { (base: Double) -> LineChartView in
                let chart = self.makeChart(num: num)
                for _ in 0..<num {
                    chart.addValue(min(1, max(0, base + Double.random(in: -0.2...0.2))))
                }
                return chart
            }
            self._values = values
            self._smoothed = values
            self.setFrameSize(NSSize(
                width: self.totalWidth(count: values.count, spacer: self.spacerState, groupStarts: []),
                height: self.frame.size.height
            ))
            self.display()
        }
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        
        var charts: [LineChartView] = []
        var values: [Double] = []
        var spacer: Int = 0
        var separatorColor: SColor = .clear
        var groupStarts: Set<Int> = []
        self.queue.sync {
            charts = self._charts
            values = self._values
            spacer = self.spacerState
            separatorColor = self.separatorColorState
            groupStarts = self._groupStarts
        }
        
        guard !charts.isEmpty else {
            self.setWidth(0)
            return
        }
        
        let count = charts.count
        let lineWidth = 1 / (NSScreen.main?.backingScaleFactor ?? 1)
        let offset = lineWidth / 2
        let slot = self.slotWidth(count: count)
        let area = self.graphAreaWidth(count: count)
        let gaps = self.gapsWidth(count: count, spacer: spacer, groupStarts: groupStarts)
        let chartHeight = self.frame.height - (offset*3)
        
        var x: CGFloat = 0
        if self.labelState {
            let letterHeight = self.frame.height / 3
            var yMargin: CGFloat = 0
            for char in self.labelCharts {
                char.draw(with: CGRect(x: 0, y: yMargin, width: self.letterWidth, height: letterHeight))
                yMargin += letterHeight
            }
            x = self.labelWidth
        }
        
        let box = NSBezierPath(roundedRect: NSRect(
            x: x + offset,
            y: offset,
            width: area + gaps - (offset*2),
            height: self.frame.height - (offset*2)
        ), xRadius: 2, yRadius: 2)
        
        if self.boxState {
            (self.isDarkMode ? NSColor.white : NSColor.black).set()
            box.stroke()
            box.fill()
        }
        
        // Clear by default, so the gaps show only the box behind them.
        var chartX: [CGFloat] = []
        var separators: [(x: CGFloat, width: CGFloat)] = []
        var cursor = x + offset
        for i in 0..<count {
            if i > 0 {
                if spacer > 0 {
                    separators.append((x: cursor, width: CGFloat(spacer)))
                }
                cursor += CGFloat(spacer)
                if groupStarts.contains(i) {
                    let extra = self.clusterSeparatorWidth(spacer: spacer)
                    separators.append((x: cursor, width: extra))
                    cursor += extra
                }
            }
            chartX.append(cursor)
            cursor += slot
        }
        if separatorColor != .clear {
            (separatorColor.additional as? NSColor ?? .clear).set()
            for separator in separators {
                NSBezierPath(rect: NSRect(
                    x: separator.x,
                    y: offset,
                    width: separator.width,
                    height: self.frame.height - (offset*2)
                )).fill()
            }
        }
        
        for (i, chart) in charts.enumerated() {
            context.saveGState()
            context.translateBy(x: chartX[i], y: offset)
            chart.setColor(self.color(for: i < values.count ? values[i] : 0))
            chart.setTransparent(!self.boxState)
            chart.setFrameSize(NSSize(width: slot, height: chartHeight))
            chart.drawChart()
            context.restoreGState()
        }
        
        if self.boxState || self.frameState {
            (self.isDarkMode ? NSColor.white : NSColor.black).set()
            box.lineWidth = lineWidth
            box.stroke()
        }
        
        self.setWidth(self.totalWidth(count: count, spacer: spacer, groupStarts: groupStarts))
    }
    
    // groupStarts: core indexes where a cluster group begins; each gets an extra separator.
    public func setValue(_ newValue: [Double], groupStarts: Set<Int> = []) {
        let values = newValue.map { min(1, max(0, $0)) }
        var charts: [LineChartView] = []
        var smoothed: [Double] = []
        self.queue.sync {
            if self._charts.count != values.count {
                let num = self.samples(count: values.count)
                self._charts = values.map { _ in self.makeChart(num: num) }
                self._smoothed = values
            }
            self._values = values
            self._groupStarts = groupStarts
            // Exponential smoothing: 1x uses the raw values, higher oversample weights the history more.
            let alpha = min(1, 1 / self.oversample)
            self._smoothed = zip(self._smoothed, values).map { $0 + ($1 - $0) * alpha }
            smoothed = self._smoothed
            charts = self._charts
        }
        for (chart, value) in zip(charts, smoothed) {
            chart.addValue(value)
        }
        self.redraw()
    }
    
    private func makeChart(num: Int) -> LineChartView {
        let chart = LineChartView(
            frame: NSRect(x: 0, y: 0, width: 1, height: Constants.Widget.height - (2*Constants.Widget.margin.y)),
            num: num,
            scale: self.scaleState,
            animation: false
        )
        chart.setGradientFill(self.gradientFillState)
        return chart
    }
    
    // Keeps every chart's sample count in step with the graph width and oversample.
    private func resizeCharts() {
        let state: (charts: [LineChartView], num: Int) = self.queue.sync {
            (self._charts, self.samples(count: self._charts.count))
        }
        state.charts.forEach { $0.reinit(state.num) }
    }
    
    private var oversample: Double {
        min(3, max(0.5, Double(self.oversampleState) ?? 1))
    }
    
    // Chart points per graph: oversample × graph width in px. At 1x there is one point per px.
    private func samples(count: Int) -> Int {
        max(2, Int((self.oversample * self.slotWidth(count: count)).rounded()))
    }
    
    private var lineOffset: CGFloat {
        (1 / (NSScreen.main?.backingScaleFactor ?? 1)) / 2
    }
    
    // Default bar graph width per value plus the graph width step, so one step moves the total by count px.
    private func slotWidth(count: Int) -> CGFloat {
        let n = CGFloat(max(1, count))
        let base = (BarChart.valuesWidth(count, offset: self.lineOffset) - (self.lineOffset*2)) / n
        return max(1, base + CGFloat(self.graphWidthState))
    }
    
    private func graphAreaWidth(count: Int) -> CGFloat {
        self.slotWidth(count: count) * CGFloat(count) + (self.lineOffset*2)
    }
    
    private var labelWidth: CGFloat {
        self.labelState ? self.letterWidth + Constants.Widget.spacing : 0
    }
    
    private func totalWidth(count: Int, spacer: Int, groupStarts: Set<Int>) -> CGFloat {
        let gaps = self.gapsWidth(count: count, spacer: spacer, groupStarts: groupStarts)
        return self.labelWidth + self.graphAreaWidth(count: count) + gaps + (Constants.Widget.margin.x*2)
    }
    
    // Spacer between every pair of graphs, plus the extra cluster separator at each group start.
    private func gapsWidth(count: Int, spacer: Int, groupStarts: Set<Int>) -> CGFloat {
        let boundaries = groupStarts.filter({ $0 > 0 && $0 < count }).count
        return CGFloat(max(0, count - 1) * spacer) + CGFloat(boundaries) * self.clusterSeparatorWidth(spacer: spacer)
    }
    
    // As wide as the spacer; 1 px when the spacer is 0, so the cluster split stays visible.
    private func clusterSeparatorWidth(spacer: Int) -> CGFloat {
        CGFloat(max(1, spacer))
    }
    
    private func graphWidthLabel(_ value: Int) -> String {
        value >= 0 ? "+\(value)" : "\(value)"
    }
    
    private func color(for value: Double) -> NSColor {
        switch self.colorState {
        case .systemAccent: return .controlAccentColor
        case .utilization: return value.usageColor()
        case .monochrome:
            if self.boxState {
                return self.isDarkMode ? NSColor.black : NSColor.white
            }
            return self.isDarkMode ? NSColor.white : NSColor.black
        default: return self.colorState.additional as? NSColor ?? .controlAccentColor
        }
    }
    
    private func key(_ name: String) -> String {
        "\(self.title)_\(self.type.rawValue)_\(name)"
    }
    
    // MARK: - Settings
    
    public override func settings() -> NSView {
        let view = SettingsContainerView()
        
        let boxSwitch = self.switchView(action: #selector(self.toggleBox), state: self.boxState)
        self.boxSettingsView = boxSwitch
        let frameSwitch = self.switchView(action: #selector(self.toggleFrame), state: self.frameState)
        self.frameSettingsView = frameSwitch
        
        view.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("Label"), component: self.switchView(
                action: #selector(self.toggleLabel),
                state: self.labelState
            )),
            PreferencesRow(localizedString("Box"), component: boxSwitch),
            PreferencesRow(localizedString("Frame"), component: frameSwitch),
            PreferencesRow(localizedString("Height"), component: self.sliderView(
                action: #selector(self.changeHeight),
                value: self.heightScale,
                initialValue: "\(self.heightScale) %",
                // same range as the line chart, 200% fills the 16 inch M2 macbook pro's menu bar with notch height
                min: 100,
                max: 200
            )),
            PreferencesRow(localizedString("Graph width"), component: self.sliderView(
                action: #selector(self.changeGraphWidth),
                value: self.graphWidthState,
                initialValue: self.graphWidthLabel(self.graphWidthState),
                min: -4,
                max: 10
            )),
            PreferencesRow(localizedString("Spacer width"), component: self.sliderView(
                action: #selector(self.changeSpacer),
                value: self.spacerState,
                initialValue: "\(self.spacerState) px",
                min: 0,
                max: 5
            )),
            PreferencesRow(localizedString("Separator color"), component: self.colorSelectView(
                action: #selector(self.toggleSeparatorColor),
                items: SColor.allColors,
                selected: self.separatorColorState.key
            )),
            PreferencesRow(localizedString("Gradient fill"), component: self.switchView(
                action: #selector(self.toggleGradientFill),
                state: self.gradientFillState
            )),
            PreferencesRow(localizedString("Color"), component: self.colorSelectView(
                action: #selector(self.toggleColor),
                items: self.colors,
                selected: self.colorState.key
            )),
            PreferencesRow(localizedString("Oversample"), component: self.selectView(
                action: #selector(self.toggleOversample),
                items: self.oversampleNumbers,
                selected: self.oversampleState
            )),
            PreferencesRow(localizedString("Scaling"), component: self.selectView(
                action: #selector(self.toggleScale),
                items: Scale.allCases.filter({ $0 != .fixed }),
                selected: self.scaleState.key
            ))
        ]))
        
        return view
    }
    
    @objc private func toggleLabel(_ sender: NSControl) {
        self.labelState = controlState(sender)
        Store.shared.set(key: self.key("label"), value: self.labelState)
        self.display()
    }
    
    @objc private func toggleBox(_ sender: NSControl) {
        self.boxState = controlState(sender)
        Store.shared.set(key: self.key("box"), value: self.boxState)
        
        if self.frameState {
            self.frameSettingsView?.state = .off
            self.frameState = false
            Store.shared.set(key: self.key("frame"), value: self.frameState)
        }
        
        self.display()
    }
    
    @objc private func toggleFrame(_ sender: NSControl) {
        self.frameState = controlState(sender)
        Store.shared.set(key: self.key("frame"), value: self.frameState)
        
        if self.boxState {
            self.boxSettingsView?.state = .off
            self.boxState = false
            Store.shared.set(key: self.key("box"), value: self.boxState)
        }
        
        self.display()
    }
    
    @objc private func changeHeight(_ sender: NSSlider) {
        let value = Int(sender.doubleValue.rounded())
        self.heightScale = value
        if let field = sender.superview?.subviews.compactMap({ $0 as? NSTextField }).first {
            field.stringValue = "\(value) %"
        }
        Store.shared.set(key: self.key("heightScale"), value: value)
        self.setHeight(CGFloat(value) / 100)
        self.display()
    }
    
    @objc private func changeGraphWidth(_ sender: NSSlider) {
        let value = Int(sender.doubleValue.rounded())
        self.queue.sync { self.graphWidthState = value }
        if let field = sender.superview?.subviews.compactMap({ $0 as? NSTextField }).first {
            field.stringValue = self.graphWidthLabel(value)
        }
        Store.shared.set(key: self.key("graphWidthPx"), value: value)
        self.resizeCharts()
        self.display()
    }
    
    @objc private func changeSpacer(_ sender: NSSlider) {
        let value = Int(sender.doubleValue.rounded())
        self.queue.sync { self.spacerState = value }
        if let field = sender.superview?.subviews.compactMap({ $0 as? NSTextField }).first {
            field.stringValue = "\(value) px"
        }
        Store.shared.set(key: self.key("spacer"), value: value)
        self.redraw()
    }
    
    @objc private func toggleSeparatorColor(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        self.queue.sync {
            self.separatorColorState = SColor.fromString(name, defaultValue: self.separatorColorState)
        }
        Store.shared.set(key: self.key("separatorColor"), value: self.separatorColorState.key)
        self.display()
    }
    
    @objc private func toggleGradientFill(_ sender: NSControl) {
        let state = controlState(sender)
        let charts: [LineChartView] = self.queue.sync {
            self.gradientFillState = state
            return self._charts
        }
        Store.shared.set(key: self.key("gradientFill"), value: state)
        charts.forEach { $0.setGradientFill(state) }
        self.display()
    }
    
    @objc private func toggleColor(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        self.colorState = SColor.fromString(name, defaultValue: self.colorState)
        Store.shared.set(key: self.key("color"), value: self.colorState.key)
        self.display()
    }
    
    @objc private func toggleOversample(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, Double(name) != nil else { return }
        self.queue.sync { self.oversampleState = name }
        Store.shared.set(key: self.key("oversample"), value: name)
        self.resizeCharts()
        self.redraw()
    }
    
    @objc private func toggleScale(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String,
              let value = Scale.allCases.first(where: { $0.key == name }) else { return }
        let charts: [LineChartView] = self.queue.sync {
            self.scaleState = value
            return self._charts
        }
        charts.forEach { $0.setScale(value) }
        Store.shared.set(key: self.key("scale"), value: name)
        self.display()
    }
}

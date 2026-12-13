import Foundation

/// Game atmosphere in SI units. Temperature follows the original layer model.
struct Atmosphere: Codable {
    static let gravity: Float = 9.80665
    let altitude: Float, temperature: Float, pressure: Float, density: Float, gravity: Float
    let densityRatio: Float, soundSpeed: Float
    let wind: Vec

    init(altitude: Float, wind: Vec = .zero) {
        self.wind = wind
        let h=max(0,altitude), gas:Float=287.05287
        self.altitude=h
        // Integrate pressure from each layer's base, preserving continuity in T, p, rho and a.
        var base:Float=0, kelvin:Float=288.15, pascals:Float=101325
        let layers:[(top:Float,lapse:Float)]=[(11000,-0.0065),(20000,0),(32000,0.001),(47000,0.0028),(51000,0),(71000,-0.0028),(84852,-0.002)]
        for layer in layers {
            let depth=max(0,min(h,layer.top)-base)
            if layer.lapse == 0 { pascals *= exp(-Self.gravity*depth/(gas*kelvin)) }
            else {
                let next=kelvin+layer.lapse*depth
                pascals *= pow(next/kelvin,-Self.gravity/(gas*layer.lapse))
                kelvin=next
            }
            base=layer.top
            if h<=layer.top {break}
        }
        // Extend the standard layers into the upper atmosphere without a density floor.
        if h>84852 {pascals *= exp(-Self.gravity*(h-84852)/(gas*kelvin))}
        temperature=kelvin; pressure=pascals; density=pascals/(gas*kelvin)
        densityRatio=density/1.225; soundSpeed=sqrt(1.4*gas*kelvin)
        gravity=Self.gravity*pow(6_371_000/(6_371_000+h),2)
    }
}

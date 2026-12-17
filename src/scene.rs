// Camera coordinates are in units of viewport height, measured from the horizon.
// A moving camera would update the framing and invalidate the city pass, not
// move the rain or the light source in screen space.
pub struct Camera {
    pub horizon: f32,
    pub center: f32,
    pub focal_length: f32,
    pub height: f32,
}

impl Camera {
    pub const WINDOW: Self = Self {
        horizon: 0.338,
        center: 0.5,
        focal_length: 0.87,
        height: 1.25,
    };

    pub fn uniforms(
        &self,
        width: u32,
        height: u32,
        time: f64,
        music: f64,
        journey: f64,
    ) -> [f32; 12] {
        // Evaluate from audible time, not accumulated frame deltas. A missed
        // frame or a suspended tab cannot put the pulse a beat behind.
        let (kick, swell) = if music >= 0.0 {
            let phase = (music % 0.5) as f32;
            let attack = 1.0 - (-phase * 130.0).exp();
            let fade = (music as f32 / 4.0).min(1.0);
            let phrase = (music * std::f64::consts::TAU / 32.0).sin() as f32;
            (attack * (-phase * 9.0).exp() * fade, phrase * fade)
        } else {
            (0.0, 0.0)
        };
        [
            width as f32,
            height as f32,
            self.center,
            self.horizon,
            self.focal_length,
            self.height,
            0.0,
            0.0,
            time as f32,
            kick,
            swell,
            journey as f32,
        ]
    }
}

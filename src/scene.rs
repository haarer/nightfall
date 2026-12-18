use crate::city::PYLON;

// Matches Scene in common.wgsl.
pub type Uniforms = [f32; 20];

// Image coordinates are measured in viewport heights from the horizon.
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
    ) -> Uniforms {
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
        // Travel follows the wet deck until the road turns onto the habitat.
        // Ease the city approach to a stop as the road bends away.
        let t = journey.max(0.0) as f32;
        let travel = 1.65 * (t - 1.6 * (1.0 - (-t / 1.6).exp()));
        let turn = ((t - 53.0) / 19.0).clamp(0.0, 1.0);
        let bank = turn * turn * (3.0 - 2.0 * turn);
        let z = travel.min(85.0) + 32.0 * (1.0 - (-(travel - 85.0).max(0.0) / 32.0).exp());
        let x = 4.0 * (z * 0.045).sin();
        // Overscan in deck space keeps both corners in view during the bank.
        let aspect = width as f32 / height as f32;
        let roll = 0.18 * bank;
        let [px, py, pz] = PYLON;
        let scale = self.focal_length / (pz - z);
        [
            width as f32,
            height as f32,
            self.center,
            self.horizon,
            self.focal_length,
            self.height,
            x,
            z,
            time as f32,
            kick,
            swell,
            journey as f32,
            aspect + 2.0 * (1.0 - self.horizon) * roll,
            1.0 + aspect * roll,
            travel,
            bank,
            (-px - x) * scale,
            (px - x) * scale,
            (py - self.height) * scale,
            (py + self.height) * scale,
        ]
    }
}

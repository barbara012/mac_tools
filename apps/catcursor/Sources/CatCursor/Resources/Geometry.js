'use strict';
// Paths are sent to Core Graphics in one numeric buffer per layer per frame.
// The first five numbers are count, x, y, sleeping and turning.
class Paths {
    constructor() {
        this.data = new Float64Array(16384);
        this.stack = [];
        this.globalAlpha = this.lineWidth = 1;
        this.fillStyle = this.strokeStyle = '#000000';
    }
    start(x,y) {
        this.n = 5;
        this.data[1] = Math.round(x);
        this.data[2] = Math.round(y);
        this.data[3] = this.data[4] = 0;
    }
    emit(...values) {
        if (this.n+values.length > this.data.length) {
            const larger = new Float64Array(2*this.data.length);
            larger.set(this.data);
            this.data = larger;
        }
        this.data.set(values,this.n);
        this.n += values.length;
    }
    finish() {
        this.data[0] = this.n;
        return this.data;
    }
    save() {
        this.stack.push([this.globalAlpha,this.fillStyle,this.strokeStyle,this.lineWidth]);
        this.emit(1);
    }
    restore() {
        [this.globalAlpha,this.fillStyle,this.strokeStyle,this.lineWidth] = this.stack.pop();
        this.emit(2);
    }
    translate(x,y) { this.emit(3,x,y); }
    scale(x,y) { this.emit(4,x,y); }
    rotate(a) { this.emit(5,a); }
    transform(...t) { this.emit(6,...t); }
    beginPath() { this.emit(7); }
    moveTo(x,y) { if (Number.isFinite(x+y)) this.emit(8,x,y); }
    lineTo(x,y) { if (Number.isFinite(x+y)) this.emit(9,x,y); }
    closePath() { this.emit(10); }
    quadraticCurveTo(...p) { if (p.every(Number.isFinite)) this.emit(11,...p); }
    bezierCurveTo(...p) { if (p.every(Number.isFinite)) this.emit(12,...p); }
    arc(x,y,r,a,b,ccw) { this.emit(13,x,y,r,a,b,+!!ccw); }
    ellipse(x,y,w,h,angle) { this.emit(14,x,y,w,h,angle); }
    clip(rule) { this.emit(15,+(rule==='evenodd')); }
    color(c) {
        if (c.startsWith('#')) {
            let rgb = c.slice(1);
            if (rgb.length === 3) rgb = rgb.replace(/./g, v=>v+v);
            this.emit(parseInt(rgb,16),this.globalAlpha);
        } else {
            const [r,g,b,a=1] = c.slice(c.indexOf('(')+1,-1).split(',').map(Number);
            this.emit((r<<16)|(g<<8)|b,a*this.globalAlpha);
        }
    }
    fill(rule) { this.emit(16,+(rule==='evenodd')); this.color(this.fillStyle); }
    stroke() { this.emit(17,this.lineWidth); this.color(this.strokeStyle); }
    rect(x,y,w,h) { this.emit(18,x,y,w,h); }
}
const petPaths = new Paths(), yarnPaths = new Paths();
let cat, yarn, held, released, grabbed, gripTime, lastX, lastY;
const sin = Math.sin(CatRig.ELEVATION), cos = Math.cos(CatRig.ELEVATION);
function reset() {
    cat = yarn = null;
    held = false;
    lastX = lastY = undefined;
}
function updatePet(now,dt,x,y,width,height,coat,size,action,dx,dy,vLeft,vTop,vRight,vBottom) {
    if (CatRig.coat !== coat) reset();
    CatRig.coat = coat;
    CatClips.animal = CatRig.animal;
    const scale = size*CatRig.ANIMALS[CatRig.animal].scale;
    if (!cat) cat = CatController.create({x,y,scale});
    cat.setScale(scale);
    cat.setBounds(width,height);
    const vl = Number.isFinite(vLeft) ? vLeft : 0;
    const vt = Number.isFinite(vTop) ? vTop : 0;
    const vr = Number.isFinite(vRight) ? vRight : width;
    const vb = Number.isFinite(vBottom) ? vBottom : height;
    const vw = Math.max(1, vr - vl);
    if (x!==lastX || y!==lastY) {
        cat.pointerMove(x,y,now);
        lastX=x; lastY=y;
    }
    if (action==='drag' && !held) beginYarn(x,y,scale,vl,vw,vt,vb);
    if (action==='drop' && held) releaseYarn(now);
    if (action==='scroll') cat.scroll(dx,dy,now);
    if (['left','right','both'].includes(action)) cat.press(action,x,y,now);
    if (action==='up' || action==='down') cat.meow(action==='up' ? 1 : 0);
    const p = cat.update(dt,now);
    petPaths.start(p.x,p.y);
    petPaths.data[3] = +(p.state==='sleep' && !yarn);
    petPaths.data[4] = +(p.state==='purr360');
    CatRig.draw(petPaths,p.pose,{x:150+p.x-petPaths.data[1],y:190+p.y-petPaths.data[2],
        scale:p.scale,view:[vl+150-p.x,vt+190-p.y,vr+150-p.x,vb+190-p.y]});
    yarnPaths.start(0,0);
    if (yarn) {
        yarn.bounds(vl,vw,vt,vb,scale,false);
        drawYarn(p,dt,now);
    }
    return petPaths.finish();
}
function ballFrame() { return yarnPaths.finish(); }
function beginYarn(x,y,scale,vLeft,vWidth,vTop,vBottom) {
    yarn = createYarn();
    yarn.bounds(vLeft,vWidth,vTop,vBottom,scale,true);
    const b = yarn.b;
    b.x = x;
    b.z = (y+b.r*cos)/sin;
    for (const [i,t] of b.tail.entries()) {
        t.x = x+i*b.r*.2;
        t.z = b.z+Math.sin(i*.62)*b.r*.42;
    }
    held = true;
    gripTime = 0;
    grabbed = cat.grab({height:b.r*1.45/scale,dy:b.r*cos});
}
function releaseYarn(now) {
    cat.drop();
    held = false;
    released = now;
    const b = yarn.b;
    const speed = Math.hypot(b.vx,b.vz);
    const factor = speed < 60 ? 0 : Math.min(1,1100/speed);
    b.vx *= factor;
    b.vz *= factor;
}
function drawYarn(p,dt,now) {
    if (!yarn) return;
    const b = yarn.b;
    if (held) {
        if (!grabbed) grabbed = cat.grab({height:b.r*1.45/p.scale,dy:b.r*cos});
        gripTime += dt;
        const g = p.grip?.g || 0, angle = p.pose.root.yaw;
        const x = p.hotspot.x, y = p.hotspot.y+b.r*cos;
        const tx = x+g*((p.grip?.x || 0)+Math.sin(angle)*b.r*.85-x);
        const ty = y+g*((p.grip?.y || 0)+Math.cos(angle)*b.r*.85*sin-y);
        const blend = Math.max(1-Math.exp(-dt/.035),Math.min(1,gripTime/.3));
        yarn.carry(b.x+(tx-b.x)*blend,b.z+(ty/sin-b.z)*blend,dt);
    } else if (now-released>=900) {
        yarn = null;
        return;
    }
    yarn.step(dt,held);
    yarnPaths.start(b.x,b.z*sin);
    yarnPaths.save();
    yarnPaths.globalAlpha = held ? 1 : Math.min(1,(900-now+released)/500);
    yarnPaths.translate(150-yarnPaths.data[1],190-yarnPaths.data[2]);
    yarn.draw(yarnPaths);
    yarnPaths.restore();
}

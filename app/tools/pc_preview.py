"""Isolated reference renderer. No capture data leaves the machine."""
import pathlib
import site
import sys
import cv2
import numpy as np
site.addsitedir(str(pathlib.Path(__file__).resolve().parents[2]/".tools"))


def splat(file):
    from plyfile import PlyData
    v = PlyData.read(str(file))["vertex"]
    # Orthographic reference view, DC colour, back-to-front Gaussian compositing.
    xyz = np.stack([v[k] for k in ("x", "y", "z")], axis=1)
    rgb = np.stack([v[f"f_dc_{i}"] for i in (2, 1, 0)], axis=1)*.282095+.5
    opacity = 1/(1+np.exp(-v["opacity"]))
    scale = np.exp(np.stack([v[f"scale_{i}"] for i in range(3)], axis=1))
    quat = np.stack([v[f"rot_{i}"] for i in range(4)], axis=1)
    quat /= np.maximum(1e-8,np.linalg.norm(quat,axis=1,keepdims=True))
    factor = 300/max(1e-6,np.ptp(xyz[:,[0,2]],axis=0).max())
    uv = (xyz[:,[0,2]]-xyz[:,[0,2]].mean(axis=0))*[factor,-factor]+[256,180]
    image = np.full((360,512,3),.12)
    for i in np.argsort(xyz[:,1])[::-1]:
        x,y = uv[i].astype(int)
        if not (0<=x<512 and 0<=y<360): continue
        w,a,b,c = quat[i]
        rot = np.array([[1-2*(b*b+c*c),2*(a*b-w*c),2*(a*c+w*b)],
                        [-2*(a*c-w*b),-2*(b*c+w*a),2*(a*a+b*b)-1]])
        m = rot*scale[i]*factor
        cov = m@m.T+np.eye(2)*.3
        radius = min(40,int(3*np.sqrt(cov.trace()))+1)
        l,r,t,u = max(0,x-radius),min(512,x+radius+1),max(0,y-radius),min(360,y+radius+1)
        dy,dx = np.mgrid[t:u,l:r]-uv[i,::-1,None,None]
        inv = np.linalg.inv(cov)
        alpha = opacity[i]*np.exp(-.5*(dx*dx*inv[0,0]+dy*dy*inv[1,1]+2*dx*dy*inv[0,1]))
        image[t:u,l:r] += alpha[:,:,None]*(rgb[i]-image[t:u,l:r])
    return np.clip(image*255,0,255).astype("uint8")


def frame(root):
    for path in root.iterdir():
        if path.suffix.lower() in (".png",".jpg"):
            img = cv2.imdecode(np.fromfile(path,dtype=np.uint8),cv2.IMREAD_COLOR)
            if img is not None: return img
    for file in root.glob("*.mp4"):
        video = cv2.VideoCapture(str(file))
        video.set(cv2.CAP_PROP_POS_FRAMES,int(video.get(cv2.CAP_PROP_FRAME_COUNT)//2))
        ok,img = video.read()
        video.release()
        if ok: return img


if __name__=="__main__":
    folder,output = map(pathlib.Path,sys.argv[1:3])
    image = None
    if sys.argv[3]=="splat":
        try:
            image = splat(next(folder.glob("*.ply")))
        except Exception:
            pass
    if image is None: image = frame(folder)
    if image is not None:
        cv2.imencode(".png",image)[1].tofile(output)

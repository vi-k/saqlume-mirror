#!/usr/bin/env python3
"""Import ACCAD Male2 BVH into the World joint clips (standard library only).

Pass the downloaded Male2_bvh.zip as the sole argument. Motion data:
Open Motion Project, ACCAD / The Ohio State University, CC BY 3.0.
https://accad.osu.edu/research/motion-lab/mocap-system-and-data
https://creativecommons.org/licenses/by/3.0/
Adaptations: coordinate normalization, resampling, cycle selection and scaling.
"""
import json, math, re, sys, zipfile
from pathlib import Path

I = [[1.,0.,0.],[0.,1.,0.],[0.,0.,1.]]
def mm(a,b): return [[sum(a[i][k]*b[k][j] for k in range(3)) for j in range(3)] for i in range(3)]
def mv(a,v): return [sum(a[i][k]*v[k] for k in range(3)) for i in range(3)]
def add(a,b): return [x+y for x,y in zip(a,b)]
def rotation(axis, angle):
 c,s=math.cos(math.radians(angle)),math.sin(math.radians(angle))
 return {'X':[[1,0,0],[0,c,-s],[0,s,c]], 'Y':[[c,0,s],[0,1,0],[-s,0,c]], 'Z':[[c,-s,0],[s,c,0],[0,0,1]]}[axis]
def parse(text):
 hierarchy,motion=text.split('MOTION')
 tokens=iter(re.findall(r'[^\s{}]+|[{}]', hierarchy))
 assert next(tokens)=='HIERARCHY'
 nodes=[]; channel_count=0
 def node(kind,parent):
  nonlocal channel_count
  name=next(tokens)
  if kind=='End': name=nodes[parent]['name']+'End'
  assert next(tokens)=='{'
  index=len(nodes)
  n={'name':name,'parent':parent,'channels':[],'offset':[0,0,0],'start':channel_count}
  nodes.append(n)
  while True:
   t=next(tokens)
   if t=='}': break
   if t=='OFFSET': n['offset']=[float(next(tokens)) for _ in range(3)]
   elif t=='CHANNELS':
    count=int(next(tokens)); n['channels']=[next(tokens) for _ in range(count)]; n['start']=channel_count; channel_count+=count
   elif t in ('JOINT','End'): node(t,index)
   else: raise ValueError(t)
 assert next(tokens)=='ROOT'; node('ROOT',-1)
 lines=motion.strip().splitlines()
 count=int(lines[0].split(':')[1]); dt=float(lines[1].split(':')[1])
 rows=[[float(v) for v in line.split()] for line in lines[2:] if line.strip()]
 assert len(rows)==count and all(len(r)==channel_count for r in rows)
 poses=[]; error=0.
 for row in rows:
  points=[]; rotations=[]
  for n in nodes:
   local=I; offset=n['offset'][:]
   for channel,value in zip(n['channels'],row[n['start']:]):
    if channel.endswith('position'): offset['XYZ'.index(channel[0])]+=value
    else: local=mm(local,rotation(channel[0],value))
   parent=n['parent']
   if parent<0: r=local; point=offset
   else:
    r=mm(rotations[parent],local); point=add(points[parent],mv(rotations[parent],offset))
    error=max(error,abs(math.dist(points[parent],point)-math.sqrt(sum(v*v for v in offset))))
   rotations.append(r); points.append(point)
  poses.append(points)
 origin=poses[0][0]
 floor=min(p[1] for pose in poses for n,p in zip(nodes,pose) if 'Toe' in n['name'])
 poses=[[[round(p[0]-origin[0],3),round(p[1]-floor,3),round(p[2]-origin[2],3)] for p in pose] for pose in poses]
 assert all(math.isfinite(v) for pose in poses for p in pose for v in p)
 return nodes, poses, dt, error

def prepare(nodes, poses, forward_motion=True):
 names={n['name']:i for i,n in enumerate(nodes)}
 def point(p,n): return p[names[n]]
 first=poses[0]
 across=[point(first,'RightUpLeg')[i]-point(first,'LeftUpLeg')[i] for i in (0,2)]
 length=math.hypot(*across); across=[v/length for v in across]
 # The hip line fixes the lateral axis. Choose its perpendicular with
 # the same sign as the recorded forward path.
 forward=[across[1],-across[0]]
 displacement=[poses[-1][0][i]-poses[0][0][i] for i in (0,2)]
 if forward_motion and math.hypot(*displacement)>30:
  assert sum(a*b for a,b in zip(displacement,forward))>0, 'Recording faces against its travel'
 leg=math.dist(point(first,'LeftUpLeg'),point(first,'LeftLeg'))+math.dist(point(first,'LeftLeg'),point(first,'LeftFoot'))
 scale=6.2/leg
 frames=[]; roots=[]
 for pose in poses:
  root=pose[0]
  def v(n):
   q=point(pose,n)
   x,z=q[0]-root[0],q[2]-root[2]
   return [scale*(x*forward[0]+z*forward[1]),scale*(x*across[0]+z*across[1]),q[1]*scale]
  hips=v('Hips'); chest=v('Neck')
  head=[(a+b)*.5 for a,b in zip(v('Head'),v('HeadEnd'))]
  frame=[hips,chest,head]
  for side in ('Left','Right'):
   hip,knee,ankle,toe=[v(side+n) for n in ('UpLeg','Leg','Foot','ToeBase')]
   end=v(side+'ToeBaseEnd'); toe=[(a+b)*.5 for a,b in zip(toe,end)]
   foot=[toe[i]-ankle[i] for i in range(3)]
   heel=[ankle[i]-foot[i]*.22 for i in range(3)]
   heel[2]=ankle[2]-.4
   frame.extend([hip,knee,ankle,heel,toe])
  for side in ('Left','Right'):
   frame.extend(v(side+n) for n in ('Arm','ForeArm','Hand'))
  frames.append([q for p in frame for q in p])
  roots.append([root[0]*scale,root[2]*scale])
 # Use a single shared ground plane; preserve captured flight and heel rise.
 floor=min(min(f[6*3+2],f[7*3+2],f[11*3+2],f[12*3+2]) for f in frames)
 for f in frames:
  for i in range(2,len(f),3):f[i]-=floor
 return frames,roots

def resample(frames,roots,dt):
 count=round((len(frames)-1)*dt*30)+1
 def at(values,t):
  x=min(len(values)-1,t/dt); a=int(x); b=min(a+1,len(values)-1); u=x-a
  return [v+(w-v)*u for v,w in zip(values[a],values[b])]
 return [at(frames,i/30) for i in range(count)],[at(roots,i/30) for i in range(count)]

def cycle(frames,roots,run):
 best=None
 for a in range(3,len(frames)//2):
  for period in range(18 if run else 27,30 if run else 42):
   b=a+period
   if b>=len(frames)-2:continue
   error=sum((x-y)**2 for x,y in zip(frames[a],frames[b]))
   if best is None or error<best[0]:best=(error,a,b)
 error,a,b=best
 out=[f[:] for f in frames[a:b+1]]
 # Remove the small seam residual gradually, retaining one complete stride.
 delta=[y-x for x,y in zip(out[0],out[-1])]
 for i,f in enumerate(out):
  u=i/(len(out)-1)
  for j in range(len(f)):f[j]-=delta[j]*u
 travel=math.dist(roots[a],roots[b])
 return out,travel

selected={'idle':'Male2_A1_Stand.bvh','walk':'Male2_B3_Walk.bvh','run':'Male2_C3_Run.bvh',
'start':'Male2_B1_StandToWalk.bvh','stop':'Male2_B2_WalkToStand.bvh','runStop':'Male2_C2_RunToStand.bvh'}
lines=['// GENERATED by tool/import_person_motion.py; do not edit.',
'// dart format off',
'// Open Motion Project, ACCAD / The Ohio State University. CC BY 3.0.',
'// https://accad.osu.edu/research/motion-lab/mocap-system-and-data',
'// https://creativecommons.org/licenses/by/3.0/',
'// Adapted: axes, scale, 30 Hz resampling, loop seams and selected intervals.',
'// Joint order: hips, chest, head; left/right hip, knee, ankle, heel, toe;',
'// left/right shoulder, elbow, hand. Coordinates: forward, right, up.',
'']
with zipfile.ZipFile(sys.argv[1]) as z:
 for key,filename in selected.items():
  nodes,poses,dt,error=parse(z.read(filename).decode())
  frames,roots=prepare(nodes,poses)
  frames,roots=resample(frames,roots,dt)
  if key in ('walk','run'):
   frames,travel=cycle(frames,roots,key=='run')
  elif key=='start':
   speeds=[math.dist(a,b) for a,b in zip(roots,roots[1:])]
   a=next(i for i,v in enumerate(speeds) if v>.025)
   frames=frames[max(0,a-3):max(0,a-3)+31]; travel=0
  elif key in ('stop','runStop'):
   # Final approach and settling, rather than the whole preceding walk.
   frames=frames[-(37 if key=='stop' else 34):]; travel=0
  else:travel=0
  lines.append('// '+filename)
  lines.append('const '+key+'MotionTravel = '+str(round(travel,5))+';')
  lines.append('const '+key+'Motion = <List<double>>[')
  for f in frames:
   lines.append('  ['+', '.join(f'{x:.4f}' for x in f)+'],')
  lines.append('];\n')
  print(key,len(frames),'frames, travel',travel)
Path('lib/world/view/person_motion_data.dart').write_text('\n'.join(lines))


# Turning takes retain articulation relative to their instantaneous hip heading.
# Their heading curve is played separately, so a turn still steps with no travel.
turns = {
 'standQuarter': ('Male2_E2_TurnAroundLeft.bvh', 14, 66, True),
 'standHalf': ('Male2_E2_TurnAroundLeft.bvh', 14, 141, True),
 'walkLeftQuarter': ('Male2_B9_WalkTurnLeft90.bvh', 66, 109, False),
 'walkRightQuarter': ('Male2_B12_WalkTurnRight90.bvh', 62, 100, False),
 'walkHalf': ('Male2_B15_WalkTurnAround.bvh', 83, 158, False),
}
turn_lines = [
 '// GENERATED by tool/import_person_motion.py; do not edit.',
 '// dart format off',
 '// Open Motion Project, ACCAD / The Ohio State University. CC BY 3.0.',
 '// https://accad.osu.edu/research/motion-lab/mocap-system-and-data',
 '// https://creativecommons.org/licenses/by/3.0/',
 '// Adapted: crop, axes, scale, resampling, hip-relative joints and root drift.',
 '// Joint order matches person_motion_data.dart. Progress drives hip heading.',
 '',
]
with zipfile.ZipFile(sys.argv[1]) as z:
 for key, (filename, start, end, standing) in turns.items():
  nodes, poses, dt, error = parse(z.read(filename).decode())
  frames, roots = prepare(nodes, poses, forward_motion=False)
  frames, roots = resample(frames, roots, dt)
  angles=[]
  for f in frames:
   angle=math.atan2(-(f[24]-f[9]),f[25]-f[10])
   if angles: angle=angles[-1]+(angle-angles[-1]+math.pi)%(2*math.pi)-math.pi
   angles.append(angle)
  total=angles[end]-angles[start]
  assert abs(total)>math.pi/3, (filename, total)
  first=poses[0]; names={n['name']:i for i,n in enumerate(nodes)}
  across=[first[names['RightUpLeg']][i]-first[names['LeftUpLeg']][i] for i in (0,2)]
  length=math.hypot(*across); across=[v/length for v in across]
  forward=[across[1],-across[0]]
  output=[]; progress=[]
  for i in range(start,end+1):
   t=(i-start)/(end-start)
   residual=[roots[i][j]-(roots[start][j]*(1-t)+roots[end][j]*t) for j in (0,1)]
   shift=[sum(a*b for a,b in zip(residual,axis)) if standing else 0 for axis in (forward,across)]
   c,s=math.cos(-angles[i]),math.sin(-angles[i]); row=[]
   for j in range(0,len(frames[i]),3):
    x,y,z0=frames[i][j:j+3]; x+=shift[0]; y+=shift[1]
    row.extend([x*c-y*s,x*s+y*c,z0])
   output.append(row); progress.append((angles[i]-angles[start])/total)
  floor=min(min(f[20],f[23],f[35],f[38]) for f in output)
  for f in output:
   for j in range(2,len(f),3):f[j]-=floor
  travel=sum(math.dist(a,b) for a,b in zip(roots[start:end],roots[start+1:end+1]))
  turn_lines.append('// '+filename)
  turn_lines.append('const '+key+'TurnTravel = '+str(round(travel,5))+';')
  turn_lines.append('const '+key+'TurnProgress = <double>['+', '.join(f'{v:.6f}'for v in progress)+'];')
  turn_lines.append('const '+key+'Turn = <List<double>>[')
  for f in output:turn_lines.append('  ['+', '.join(f'{v:.4f}'for v in f)+'],')
  turn_lines.append('];\n')
  print(key,len(output),'turn frames, angle',math.degrees(total),'travel',travel)
Path('lib/world/view/person_turn_data.dart').write_text('\n'.join(turn_lines))

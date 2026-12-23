"""Downloads a small labelled image set: sets.py <folder>. File names are <expected>__<set>_<n>.jpg"""
import json,sys,time,urllib.request as u,urllib.parse as p,os
from concurrent.futures import ThreadPoolExecutor as T
H={'User-Agent':'vision-eval/1.0'}; D=sys.argv[1]; os.makedirs(D,exist_ok=True)
SETS=[('MONEY','receipts','mychen76/invoices-and-receipts_ocr_v1',[0,40,90,140,190,260,330,400,500,600,700,800]),
('MONEY','arinvoice','KhalfounMehdi/arabic-latin-invoices-synthetic',[0,7,15,22,31,40,55,70]),
('HEALTH','tnmedicine','Malek-Messaoudi/Tunisian_Medicine_Boxes',[0,5,12,20,28,36,45,52]),
('HEALTH','prescription','chinmays18/medical-prescription-dataset',[0,10,25,40]),
('GENERAL','food','ethz/food101',[0,1500,4000,9000,20000,40000]),
('GENERAL','pets','microsoft/cats_vs_dogs',[0,300,13000,18000]),
('GENERAL','scenes','lmms-lab/COCO-Caption',[0,60,130,250,400,700,900,1500]),
('GENERAL','screens','Voxel51/rico',[0,50,100,200,300]),
('GENERAL','screens2','rootsautomation/ScreenSpot',[0,300,600,900,1200,1500]),
('GENERAL','olddocs','jordyvl/rvl_cdip_100_examples_per_class',[0,60,150,220,300,370,450])]
def j(x):
    for i in range(3):
        try: return json.loads(u.urlopen(u.Request(x,headers=H),timeout=30).read())
        except Exception as e: err=str(e)[:90]; time.sleep(2+3*i)
    return {'err':err}
def one(s):
    want,name,ds,offs=s
    sp=j('https://datasets-server.huggingface.co/splits?dataset='+p.quote(ds)).get('splits')
    if not sp: return f'{name}: no splits'
    ok=0; last=''
    for o in offs:
        r=j(f"https://datasets-server.huggingface.co/rows?dataset={p.quote(ds)}&config={p.quote(sp[0]['config'])}&split={sp[0]['split']}&offset={o}&length=1")
        for row in r.get('rows',[]):
            im=next((v for v in row['row'].values() if isinstance(v,dict) and 'src' in v),None)
            if im:
                try: b=u.urlopen(u.Request(im['src'],headers=H),timeout=30).read(); open(f'{D}/{want}__{name}_{o}.jpg','wb').write(b); ok+=1
                except Exception as e: last=str(e)[:60]
        last=r.get('err',last)
    return f'{name}: {ok}/{len(offs)} {last}'
with T(4) as ex:
    for m in ex.map(one,SETS): print(m)
